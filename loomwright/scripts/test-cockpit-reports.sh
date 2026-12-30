#!/usr/bin/env bash
# test-cockpit-reports.sh — runs every report the cockpit declares and checks its output against the declaration.
#
# The cockpit (capabilities.json `reports` / `actions` / `signals`, generated from docs/cockpit.json by
# build-capabilities.sh; contract: docs/CAPABILITIES_CONTRACT.md §"Cockpit") is what Loomwright Studio's Backlog,
# Cleanup and Insights tabs read. A report whose script, args or output shape drifts from the declaration would
# empty a tab silently, so this test RUNS each one, the way Studio does (bash, the checkout as cwd, the host switch
# on), in a scratch git checkout seeded with one requirement:
#   (P)  the published sections equal the source with its source-only keys (`check`, `command`) removed
#   (R)  each report exits 0 and prints its declared format: one JSON object (`json`), or JSONL whose every line
#        is an object (`jsonl`); no top-level `error` string (Studio reads that as unreadable)
#   (V)  a declared schema_version equals the output's; a null one means the output carries none
#   (J)  the one RFC 6901 resolver (ptr_get) F and S use: on a literal document, an array index resolves, a
#        numeric segment on an object is a key, `~1` is `/`, and a step that does not apply is null
#   (F)  every `check.fields` pointer resolves (RFC 6901: a numeric segment indexes an array) to a value of its
#        declared type (`a|b` = either)
#   (S)  every signal's field resolves (RFC 6901: array indices resolve) in its report's output, numeric for
#        gt/gte/lt/lte, an array, object or string for empty/non_empty, and a scalar for eq/ne
#   (H)  a report declared host_mode_safe: true leaves `git status --porcelain --ignored` unchanged
#   (I)  a report that declares needs_input is run with each placeholder filled: `<runfile>` with a seeded parent run
#        file in the scratch checkout (created before the first such report runs, so H still compares that report's
#        own before and after), `<prs>` with two PR numbers; any other placeholder has no test value and fails
#   (A)  each action's args, its placeholders filled with a path that is not a run file and dummy values, are
#        accepted by the script's own parser (no usage error, exit 2) and write nothing in the checkout
# Hermetic except for what the reports read themselves (the process table, the disks); no network is needed —
# the backlog's GitHub lookup has no remote here.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/.." && pwd)"
SRC="$PLUGIN/docs/cockpit.json"
CAPS="$PLUGIN/capabilities.json"
command -v jq >/dev/null 2>&1 || { echo "test-cockpit-reports: jq required" >&2; exit 1; }
[ -f "$SRC" ] || { echo "test-cockpit-reports: $SRC not found" >&2; exit 1; }
[ -f "$CAPS" ] || { echo "test-cockpit-reports: $CAPS not found" >&2; exit 1; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/test-cockpit-reports.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

pass=0; fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
no() { fail=$((fail + 1)); echo "FAIL $1"; }

# (P) the published sections are the source, minus its source-only keys
want="$(jq -S '{reports: [.reports[] | del(.check)], actions: [.actions[] | del(.command)], signals: [.signals[] | .resolve.args = (.resolve.args // [])]}' "$SRC")"
got="$(jq -S '{reports: .reports, actions: .actions, signals: .signals}' "$CAPS")"
if [ "$want" = "$got" ]; then ok "P  capabilities.json cockpit sections == docs/cockpit.json minus source-only keys"
else no "P  capabilities.json cockpit sections differ from docs/cockpit.json — run: bash loomwright/scripts/build-capabilities.sh"; fi
ncaps="$(jq '.reports // [] | length' "$CAPS")"
[ "$ncaps" -gt 0 ] && ok "P  the contract declares $ncaps report(s)" || no "P  the contract declares no report"
nrep="$(jq '.reports | length' "$SRC")"

# A scratch checkout the way Studio meets a workspace: a git repo with one requirement.
co="$tmp/checkout"
mkdir -p "$co/.supervisor/requirements/q"
git -C "$co" init -q -b main 2>/dev/null || { git -C "$co" init -q && git -C "$co" checkout -q -b main; }
git -C "$co" -c user.email=t@example.invalid -c user.name=t commit -q --allow-empty -m init
printf '# Item one\n\nA requirement for the cockpit test.\n' > "$co/.supervisor/requirements/q/01-one.md"
state="$tmp/host-state"; mkdir -p "$state"
# Every path git sees (untracked files one by one, ignored ones too) plus a checksum of every file outside .git, so
# a write under an untracked directory such as .supervisor/ is seen, not folded into one `?? .supervisor/` line.
snapshot() {
  git -C "$co" status --porcelain --ignored --untracked-files=all
  ( cd "$co" && find . -path ./.git -prune -o -type f -print | env LC_ALL=C sort | while IFS= read -r f; do cksum "$f"; done )
}

# seed_run — a parent run file (two lanes' worth of `- parallel:`, the one requirement queued) for a report that
# takes <runfile>; committed, so the checkout is clean again before the report runs.
seedrun="$co/.supervisor/automate/automate-2026-01-01-000000.md"
seed_run() {
  mkdir -p "$co/.supervisor/automate"
  printf '# Automate Run: automate-2026-01-01-000000\n\n## Status: running\n\n## Run Config\n- mode: safe | limit: 1\n- parallel: 2\n\n## Queue\n- [ ] .supervisor/requirements/q/01-one.md\n\n## Current\n- item: null | status: null\n\n## Progress\n- 2026-01-01T00:00:00Z run created\n' > "$seedrun"
  git -C "$co" add -A >/dev/null 2>&1
  git -C "$co" -c user.email=t@example.invalid -c user.name=t commit -q -m seed-run >/dev/null 2>&1
}

# jtype VALUE-JSON — prints the JSON type name of one value
jtype() { jq -r 'type' <<<"$1"; }

# PTR_GET — the ONE RFC 6901 resolver legs F, S and J use: split on `/`, unescape `~1` then `~0`; a segment
# `0` or `[1-9][0-9]*` indexes an array, any segment is a key of an object; a step that does not apply (a
# word on an array, an index past the end, a scalar) is null, never a jq error. `"" | split("/")` is [] in jq,
# so the tail is split with a trailing `/` added and its last element dropped (`/` is the key "").
PTR_GET='def ptr_get($p): if $p == "" then . else
  reduce (($p[1:] + "/") | split("/") | .[:-1][] | gsub("~1"; "/") | gsub("~0"; "~")) as $k (.;
    if type == "array" then (if ($k | test("^(0|[1-9][0-9]*)$")) then .[$k | tonumber] else null end)
    elif type == "object" then .[$k] else null end) end;'

# (J) the resolver itself, on a literal document: array indices resolve, a numeric segment on an object is a
# key, `~1` is `/`, and a step that does not apply is null
jdoc='{"a":[{"b":1}],"0":{"x":2},"c/d":3}'
for jcase in '/a/0/b 1' '/0/x 2' '/c~1d 3' '/a/x null' '/a/5/b null'; do
  jp="${jcase%% *}"; jwant="${jcase#* }"
  jgot="$(jq -c --arg p "$jp" "$PTR_GET"' ptr_get($p)' <<<"$jdoc" 2>&1)"
  [ "$jgot" = "$jwant" ] && ok "J  ptr_get $jp is $jwant" || no "J  ptr_get $jp is $jgot, want $jwant"
done

i=0
while [ "$i" -lt "$nrep" ]; do
  r="$(jq -c ".reports[$i]" "$SRC")"; i=$((i + 1))
  name="$(jq -r '.name' <<<"$r")"; script="$(jq -r '.script' <<<"$r")"
  fmt="$(jq -r '.check.format' <<<"$r")"; sv="$(jq -c '.schema_version' <<<"$r")"; safe="$(jq -r '.host_mode_safe' <<<"$r")"
  args=(); unfilled=""
  while IFS= read -r a; do
    case "$a" in
      "<runfile>") [ -f "$seedrun" ] || seed_run; args+=("$seedrun") ;;
      "<prs>") args+=("7,8") ;;
      "<"*">") unfilled="$unfilled $a"; args+=("$a") ;;
      *) args+=("$a") ;;
    esac
  done < <(jq -r '.args[]' <<<"$r")
  [ -z "$unfilled" ] || { no "I  $name: no test value for placeholder(s)$unfilled"; continue; }
  case " ${args[*]-} " in *" $seedrun "*) ok "I  $name: <runfile> filled with a seeded parent run file" ;; esac
  before="$(snapshot)"
  out="$tmp/$name.out"
  ( cd "$co" && LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$state" bash "$PLUGIN/$script" ${args[@]+"${args[@]}"} ) >"$out" 2>"$tmp/$name.err" </dev/null
  rc=$?
  [ "$rc" -eq 0 ] && ok "R  $name: exit 0" || { no "R  $name: exit $rc — $(head -c 300 "$tmp/$name.err")"; continue; }

  # (R) the format; `doc` is the object the pointers read: the JSON object, or for jsonl each line in turn
  docs=()
  case "$fmt" in
    json)
      if jq -e 'type == "object"' "$out" >/dev/null 2>&1 && [ "$(jq -s 'length' "$out")" = 1 ]; then
        ok "R  $name: one JSON object"; docs=("$(jq -c . "$out")")
      else no "R  $name: not one JSON object"; continue; fi ;;
    jsonl)
      bad=0; n=0
      while IFS= read -r line; do
        [ -n "$line" ] || continue
        n=$((n + 1)); jq -e 'type == "object"' <<<"$line" >/dev/null 2>&1 || bad=1; docs+=("$line")
      done <"$out"
      if [ "$bad" = 0 ] && [ "$n" -gt 0 ]; then ok "R  $name: $n JSONL object line(s)"; else no "R  $name: not JSONL objects"; continue; fi ;;
    *) no "R  $name: unknown check.format '$fmt'"; continue ;;
  esac
  if jq -e 'has("error") and (.error | type == "string")' <<<"${docs[0]}" >/dev/null 2>&1; then
    no "R  $name: answers a top-level error: $(jq -r .error <<<"${docs[0]}")"
  else ok "R  $name: no top-level error"; fi

  # (V) schema_version
  if [ "$fmt" = json ]; then
    have="$(jq -c '.schema_version // null' <<<"${docs[0]}")"
    [ "$have" = "$sv" ] && ok "V  $name: schema_version $sv" || no "V  $name: declares schema_version $sv, prints $have"
  fi

  # (F) fields
  while IFS=$'\t' read -r ptr want_t; do
    [ -n "$ptr" ] || continue
    for d in "${docs[@]}"; do
      v="$(jq -c --arg p "$ptr" "$PTR_GET"' ptr_get($p)' <<<"$d")"
      t="$(jtype "$v")"
      case "|$want_t|" in *"|$t|"*) ok "F  $name $ptr is $t" ;; *) no "F  $name $ptr is $t, declared $want_t" ;; esac
    done
  done < <(jq -r '.check.fields | to_entries[] | "\(.key)\t\(.value)"' <<<"$r")

  # (S) the signals that read this report
  while IFS=$'\t' read -r sid ptr op; do
    [ -n "$sid" ] || continue
    v="$(jq -c --arg p "$ptr" "$PTR_GET"' ptr_get($p)' <<<"${docs[0]}")"
    t="$(jtype "$v")"
    case "$op" in
      gt|gte|lt|lte) want_t="number" ;;
      empty|non_empty) want_t="array|object|string" ;;
      *) want_t="number|string|boolean" ;;
    esac
    case "|$want_t|" in *"|$t|"*) ok "S  signal $sid: $ptr is $t ($op)" ;; *) no "S  signal $sid: $ptr is $t, $op needs $want_t" ;; esac
  done < <(jq -r --arg n "$name" '.signals[] | select(.report == $n) | "\(.id)\t\(.field)\t\(.op)"' "$SRC")

  # (H) host-mode safe ⇒ the checkout is untouched
  if [ "$safe" = true ]; then
    after="$(snapshot)"
    [ "$before" = "$after" ] && ok "H  $name: checkout unchanged under host mode" \
      || no "H  $name: host_mode_safe but the checkout changed: $(diff <(echo "$before") <(echo "$after") | head -5 | tr '\n' ' ')"
  fi
done

# Every signal names a report that was run.
while IFS= read -r sid; do
  [ -n "$sid" ] && no "S  signal $sid names a report that is not declared"
done < <(jq -r '[.reports[].name] as $r | .signals[] | select(.report as $x | any($r[]; . == $x) | not) | .id' "$SRC")

# (A) each action's args are accepted by its script's own parser. Filled with a path that is not a run file and
# a row id that does not exist, every action must refuse that target, never its arguments (a usage error, exit 2).
notrun="$co/not-a-run-file.md"; printf 'not a run file\n' >"$notrun"; git -C "$co" add -A >/dev/null 2>&1
git -C "$co" -c user.email=t@example.invalid -c user.name=t commit -q -m seed >/dev/null 2>&1
while IFS= read -r a; do
  [ -n "$a" ] || continue
  name="$(jq -r .name <<<"$a")"; script="$(jq -r .script <<<"$a")"
  args=(); home="${HOME:-}"
  while IFS= read -r x; do
    case "$x" in
      "<ids>") args+=("nosuch-00000000") ;;
      # A well-formed fingerprint of no setup; and an approve never gets near the real approved file.
      "<review_id>") args+=("$(printf '%064d' 0)"); home="$tmp/approve-home"; mkdir -p "$home" ;;
      "<runfile>") args+=("$notrun") ;;
      "<"*">") args+=("cockpit test value") ;;
      *) args+=("$x") ;;
    esac
  done < <(jq -r '.args[]' <<<"$a")
  before="$(snapshot)"
  # env -u CI: janitor's act is report-only when CI is set (GitHub Actions sets it on every step).
  ( cd "$co" && env -u CI HOME="$home" LOOMWRIGHT_HOLD_NOTIFY_CMD=true bash "$PLUGIN/$script" ${args[@]+"${args[@]}"} ) >"$tmp/act.out" 2>&1 </dev/null
  rc=$?
  # A usage error is exit 2; the refusal of the bogus target is a `refused` line in any case (janitor's act
  # reports a refused row id and exits 0, automate-hold exits 1, setup-routing prints `REFUSED (<reason>)`).
  if [ "$rc" -eq 2 ]; then no "A  $name: the script refused its declared args as a usage error: $(head -c 300 "$tmp/act.out")"
  elif grep -qi 'refused' "$tmp/act.out"; then ok "A  $name: declared args accepted; bogus target refused (exit $rc)"
  else no "A  $name: no refusal of a bogus target (exit $rc): $(head -c 300 "$tmp/act.out")"; fi
  [ "$before" = "$(snapshot)" ] && ok "A  $name: refusal wrote nothing in the checkout" || no "A  $name: a refusal changed the checkout"
done < <(jq -c '.actions[]' "$SRC")

echo
echo "test-cockpit-reports: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
