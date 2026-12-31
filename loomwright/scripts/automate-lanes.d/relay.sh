# _lanes_hook_root <cwd> — prints the lane checkout a hook's cwd belongs to; returns 1 when none.
# A question asked from a worker's linked worktree (../{repo}-{task_id}-{slug}: OUTSIDE the lane dir,
# no lane.json) must still reach the LANE's inbox, so the cwd's own toplevel is not enough: the lane is
# the MAIN checkout of the cwd's repository, the parent of its git common dir. `--path-format=absolute`
# needs git >= 2.31; an older git (no absolute answer) is asked again from the toplevel, where its
# relative answer resolves unambiguously. Candidates, first holding a non-empty lane.json wins: that
# main checkout, the cwd's toplevel, the cwd itself.
_lanes_hook_root() {
  local cwd="$1" top gcd main="" c nl
  nl="$(printf '\nx')"; nl="${nl%x}"
  top="$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null)"
  gcd="$(git -C "$cwd" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  case "$gcd" in *"$nl"*|"") gcd="" ;; /*) ;; *) gcd="" ;; esac
  if [ -z "$gcd" ] && [ -n "$top" ]; then
    gcd="$(git -C "$top" rev-parse --git-common-dir 2>/dev/null)"
    case "$gcd" in *"$nl"*|"") gcd="" ;; /*) ;; *) gcd="$(cd "$top" 2>/dev/null && cd "$gcd" 2>/dev/null && pwd -P)" ;; esac
  fi
  [ -n "$gcd" ] && [ "$(basename "$gcd")" = .git ] && main="$(dirname "$gcd")"
  for c in "$main" "$top" "$cwd"; do
    [ -n "$c" ] && [ -s "$c/.supervisor/lane.json" ] && { printf '%s' "$c"; return 0; }
  done
  return 1
}

# ==================================================================================================
# relay-hook — PreToolUse[AskUserQuestion]: answer recorded ⇒ allow + updatedInput, else record + defer.
#              PermissionRequest[AskUserQuestion] (bundled call, defer ignored) ⇒ deny with a re-ask.
lanes_relay_hook() {
  local in ev cwd root id q a
  in="$(cat)"
  ev="$(jq -r '.hook_event_name // empty' <<<"$in" 2>/dev/null)"
  if [ "$ev" = "PermissionRequest" ]; then
    echo '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"AskUserQuestion must be the ONLY tool call in its turn (the answer is relayed to the owner). Call AskUserQuestion again, alone, in a turn of its own."}}}'
    return 0
  fi
  [ "$ev" = "PreToolUse" ] || { echo '{}'; return 0; }
  # >>> phase-dir routing (fresh session per phase, D2): a phase session's hook environment names its
  # phase dir, so its question goes there — never to a lane inbox, even inside a lane clone (whose own
  # relay hook then fires with the same variable and writes the same file: idempotent) — and the lane
  # lookup below is skipped. Unset ⇒ everything below is unchanged.
  if [ -n "${LOOMWRIGHT_PHASE_DIR:-}" ]; then _lanes_relay_phase "$in"; return 0; fi
  # <<< phase-dir routing
  cwd="$(jq -r '.cwd // empty' <<<"$in" 2>/dev/null)"; [ -n "$cwd" ] || cwd="${CLAUDE_PROJECT_DIR:-$PWD}"
  root="$(_lanes_hook_root "$cwd")" || { echo '{}'; return 0; }   # HOOK-ROOT
  [ -s "$root/.supervisor/lane.json" ] || { echo '{}'; return 0; }
  id="$(jq -r '.tool_use_id // empty' <<<"$in" 2>/dev/null)"
  case "$id" in ''|*[!A-Za-z0-9_-]*) echo '{}'; return 0 ;; esac
  q="$root/.supervisor/inbox/questions/$id.json"; a="$root/.supervisor/inbox/answers/$id.json"
  mkdir -p "$(dirname "$q")" "$(dirname "$a")" 2>/dev/null
  if [ ! -s "$a" ]; then
    jq -c --arg at "$(now_utc)" '{id: .tool_use_id, asked_at: $at, questions: .tool_input.questions}' <<<"$in" > "$q.tmp.$$" \
      && mv "$q.tmp.$$" "$q" && _lanes_supersede_older "$root" "$id"
    # No policy answer (policy null, `human`, any error) ⇒ exactly the pre-policy defer.
    _lanes_policy_apply "$root" "$q" "$a" \
      || { _lanes_relay_defer; return 0; }
  fi
  _lanes_relay_allow "$in" "$a" "automate-lanes.sh lane-answer"
}

# _lanes_relay_defer — THE unanswered branch's reply (lane and phase session alike): `defer`, so the
# headless session stops on the question until an answer file exists and the session is resumed.
_lanes_relay_defer() { echo '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"defer"}}'; }

# _lanes_relay_allow <hook JSON> <answer_file> <human writer> — the answered branch's reply: `allow` with
# `updatedInput.answers` (+ the note as `annotations`). The reason says who answered: the policy; the owner, or the
# one the answer file's `answered_by` names (`--answered-by`), through the human writer (`automate-lanes.sh lane-answer`
# for a lane, `automate-lanes.sh phase-answer` for a phase session); without the field, or with a name those verbs
# would refuse, that it is not known, never that it was the owner. `additionalContext` carries the same words: an
# allow's reason is shown to the user, not to the model, and the ask tool's own result reads as the user's. An answer
# file carrying an AUT-DISMISS `selection` and no note annotates the picks as a numbers-only note ("1, 3") — the
# pre-selection form a lane session may still copy into its --result; the driver itself reads the structured
# `selection` from the answer file (automate-next-step.sh ns_lane_selection), so the decision never rests on that copy.
_lanes_relay_allow() {
  jq -c --slurpfile ans "$2" --arg hw "$3" '
    ($ans[0].answers) as $A
    | (if ($ans[0].note // "") == "" and ($ans[0].selection.picks | type) == "array"
       then ($ans[0].selection.picks | map(tostring) | join(", ")) else $ans[0].note end) as $N
    | ($ans[0].answered_by | if type == "string" and test("\\A[A-Za-z0-9][A-Za-z0-9 _.,-]{0,47}\\z") then . else null end) as $by
    | (if $ans[0].source == "policy"
       then "answered by the stamped lane policy (gate \($ans[0].gate // "?"), policy_sha \(($ans[0].policy_sha // "?")[0:12])) via automate-lanes.sh relay-hook"
       elif $by == "owner" then "answered by the owner via \($hw)"
       elif $by != null then "answered by \($by), not the owner, via \($hw)"
       else "answered via \($hw); who answered was not recorded, so do not call it the owner\u0027s decision" end) as $why
    | {hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "allow",
        permissionDecisionReason: $why, additionalContext: "This question was \($why).",
        updatedInput: ({questions: .tool_input.questions, answers: $A}
          + (if ($N // "") == "" then {} else {annotations: ($A | with_entries(.value = {notes: $N}))} end))}}' <<<"$1"
}

# _lanes_phase_dir_ok <dir> — 0 only for an existing ABSOLUTE phase dir `<checkout>/.supervisor/automate/
# <run_id>.phase/<phase>` (<phase> launch-pad | supervisor | drain; no `.`/`..` or empty component).
_lanes_phase_dir_ok() {
  local pd="$1" run
  case "$pd" in /*) ;; *) return 1 ;; esac
  case "$pd/" in *//*|*/./*|*/../*) return 1 ;; esac
  case "${pd##*/}" in launch-pad|supervisor|drain) ;; *) return 1 ;; esac
  run="${pd%/*}"; run="${run##*/}"
  case "$run" in .*|*[!A-Za-z0-9_.-]*) return 1 ;; ?*.phase) ;; *) return 1 ;; esac
  case "${pd%/*/*}" in */.supervisor/automate) ;; *) return 1 ;; esac
  [ -d "$pd" ]
}

# _lanes_relay_phase <hook JSON> — relay-hook inside a phase session (LOOMWRIGHT_PHASE_DIR set): the same
# question / answer JSON shapes as a lane, under <phase dir>/inbox/{questions,answers}/. No policy lookup
# (the lane policy is lane-only: every phase question reaches the coordinator) and no supersede step
# (phase-wait reads the id the session deferred on). A variable naming no valid phase dir ⇒ `{}`, never a
# lane inbox write. Always exit 0, like the hook itself.
_lanes_relay_phase() {
  local in="$1" pd="${LOOMWRIGHT_PHASE_DIR%/}" id q a
  _lanes_phase_dir_ok "$pd" || { echo '{}'; return 0; }
  id="$(jq -r '.tool_use_id // empty' <<<"$in" 2>/dev/null)"
  case "$id" in ''|*[!A-Za-z0-9_-]*) echo '{}'; return 0 ;; esac
  q="$pd/inbox/questions/$id.json"; a="$pd/inbox/answers/$id.json"
  mkdir -p "$(dirname "$q")" "$(dirname "$a")" 2>/dev/null
  if [ ! -s "$a" ]; then
    jq -c --arg at "$(now_utc)" '{id: .tool_use_id, asked_at: $at, questions: .tool_input.questions}' <<<"$in" > "$q.tmp.$$" \
      && mv "$q.tmp.$$" "$q" || rm -f "$q.tmp.$$"
    _lanes_relay_defer
    return 0
  fi
  _lanes_relay_allow "$in" "$a" "automate-lanes.sh phase-answer"
}

# _lanes_policy_apply <lane_root> <question_file> <answer_file> — B6: the lane's OWN hook applies a
# policy answer. Returns 1 (caller defers to the human, unchanged) unless lane.json carries a `policy`
# object, `lane-policy.sh decide` answers EVERY question of the call, that answer passes
# _lanes_validate_answers (the owner's own validator) and the answer file is written. The answer file
# mirrors lane-answer's shape with `source: "policy"`, `policy_sha`, `gate` (the call's catalog codes,
# comma-joined) and `via: "policy"`. The `## Progress` line is fail-SAFE: a failed append never blocks
# the answer (the answer file is the record the lane reads).
_lanes_policy_apply() {
  local root="$1" q="$2" af="$3" lj="$1/.supervisor/lane.json" dec ain out sha gate run line
  jq -e '(.policy | type) == "object"' "$lj" >/dev/null 2>&1 || return 1
  [ -s "$q" ] || return 1
  dec="$(bash "$POLICY" decide "$q" --policy-json "$lj" 2>/dev/null </dev/null)" || return 1
  jq -e 'type == "object" and length > 0' >/dev/null 2>&1 <<<"$dec" || return 1   # `human` ⇒ the owner
  ain="$(jq -c '{answers: .}' <<<"$dec" 2>/dev/null)" || return 1
  out="$(_lanes_validate_answers "$q" "$ain")" || return 1
  jq -e 'type == "object" and length > 0' >/dev/null 2>&1 <<<"$out" || return 1
  sha="$(jq -r '.policy.policy_sha // empty' "$lj" 2>/dev/null)"; [ -n "$sha" ] || return 1
  gate="$(jq -r '[.questions[]?.header // "?"] | join(",")' "$q" 2>/dev/null)" || return 1
  # source: "policy" — the policy writer's shape; lane-answer's human writer stays byte-identical.
  if ! { jq -n --argjson a "$out" --arg sha "$sha" --arg gate "$gate" --arg at "$(now_utc)" \
      '{answers: $a, note: null, source: "policy", policy_sha: $sha, gate: $gate, via: "policy", at: $at}' > "$af.tmp.$$" \
      && mv "$af.tmp.$$" "$af"; }; then
    rm -f "$af.tmp.$$"; return 1
  fi
  run="$(jq -r '.run_id // empty' "$lj" 2>/dev/null)"
  case "$run" in ''|*/*|.*) return 0 ;; esac
  line="policy answer: $(jq -r --argjson a "$out" '[.questions[] | "\(.header // "?") → \($a[.question] // "?")"] | join(", ")' "$q" 2>/dev/null) (policy_sha ${sha:0:12})"
  bash "$HELPERS" progress-append "$root/.supervisor/automate/$run.md" "$line" >/dev/null 2>&1 || true
  return 0
}

# ==================================================================================================
# lane-answer <lane_dir> <tool_use_id|scope_hold> --owner-command '<cmd>' [--via <client>] [--answered-by <who>]
#             [--answer <label> [--note-file <path>] [--selection <n,m>] | --answers-file <path>]   (neither flag: stdin answers JSON)
# lane-answer <lane_dir> --deliver-pending --owner-command '<cmd>'   (no answer flag, no --answered-by: it delivers the stored one)
#
# A HELD answer is never lost (parallel-automate/23 F2): when admission holds the resume (exit 4), the
# VALIDATED answers, the note and `via` — never an owner command — are kept coordinator-side in
# <primary>/.supervisor/automate/<parent_run_id>.<lane>.answer-pending.json and nothing is written
# into the lane. lane-status only SHOWS that lane as `answer_pending`. Delivery is the second form,
# run by the coordinator's `/automate --resume <run_id>` poll with the command the owner typed in
# THAT session: it re-runs the full _lanes_gate (authority, liveness, regime, admission) and re-checks
# the stored answers against the recorded question's labels AND the lane's still-deferred tool_use_id
# (a mismatch refuses and discards the pending file). Honest limit: the re-check proves the stored
# answer is a VALID label for the question still pending — not that the owner chose it. That is the
# same trust level as the lane inbox's answer file relay-hook reads; the pending file is not
# owner-authenticated, which is why it can never carry, or stand in for, an owner command. One pending
# file per lane, last write wins: a second HELD lane-answer for the same question replaces the first
# (how the owner corrects a kept answer). A discard leaves the question unanswered, so lane-status
# reads that lane awaiting_input again — never held_for_load. A resume refused for a missing gate
# opt-out (launch contract 3a) keeps the validated answer pending the same way (exit 3, not 4).
_lanes_pending_file() { printf '%s' "$LN_PRIMARY/.supervisor/automate/$LN_PARENT.$LN_LANE.answer-pending.json"; }
# _lanes_arm_answer_check — an answer the owner gave must reach the lane: arm the bounded check
# (automate-auto-resume.sh arm-answer: a detached `fire --trigger answer` after the bound), which delivers a
# still-HELD answer or continues a lane that did not relaunch after it. Fail-safe, prints nothing; disarmed by
# LOOMWRIGHT_AUTO_RESUME_ARM=0 (skills/automate-loop/lanes.md §"Auto-resume").
_lanes_arm_answer_check() {
  bash "$HERE/automate-auto-resume.sh" arm-answer "$LN_PRIMARY/.supervisor/automate/$LN_PARENT.md" </dev/null >/dev/null 2>&1
  return 0
}

# _lanes_validate_answers <question_file> <input JSON> [typed] — prints {<question>: "<label[,label…]>"} or
# fails with the refusal text: exactly the question's own option labels (multiSelect: comma-joined,
# every way of cutting the answer at its commas into known labels is tried — a label may itself
# contain a comma — exactly one cut ⇒ accepted; none ⇒ unknown label, refusing the whole answer;
# more than one ⇒ ambiguous).
# `typed` (lane-answer only): a question may instead take the owner's own words from the input's `other`
# object ({"<index>": "<text>"}, "Other" in a host): only when `answers` picks nothing for it (a pick and a
# typed answer on one question is refused), every control character but newline and tab removed, then not
# blank and at most 2,000 characters. The text is the value printed for that question, exactly where a
# picked label goes. Without `typed`, any `other` is refused (scope_hold, phase-answer, the lane policy).
_lanes_validate_answers() {
  jq -c --argjson in "$2" --arg typed "${3:-}" '
    def cuts($labels): if length == 0 then [[]] else
      [range(1; length + 1) as $k | (.[0:$k] | join(",") | sub("^ +"; "") | sub(" +$"; "")) as $h
        | select(any($labels[]; . == $h)) | (.[$k:] | cuts($labels))[] | [$h] + .] end;
    def clean: explode | map(select(. == 9 or . == 10 or (. >= 32 and . != 127 and (. < 128 or . > 159)))) | implode;
    .questions as $qs | ($qs | length) as $n
    | (if $in.other == null then {}
       elif $typed != "typed" then error("a typed answer (\"other\") is not accepted here: answer with one of the question'"'"'s own option labels")
       elif ($in.other | type) != "object" then error("\"other\" is an object of typed answers keyed by question number")
       else $in.other end) as $other
    | ($in.answers // (if $other == {} then null else {} end)) as $picks
    | if ($picks | type) != "object" then error("an answer is one of the question'"'"'s own option labels per question (a note alone is never the decision)") else . end
    | ([$picks | keys[]] | map(select(. as $k | $other | has($k)))) as $both
    | if ($both | length) > 0 then ($both[0] | tonumber? // null) as $b
        | error("question \(if $b == null then $both[0] else $b + 1 end): both a picked label and a typed answer — give one") else . end
    | if ([($picks | keys[]), ($other | keys[])] | map(tonumber? // -1) | sort) != [range(0; $n)] then error("need exactly one answer for each of the \($n) question(s)") else . end
    | reduce range(0; $n) as $i ({}; ($i | tostring) as $k
        | if ($other | has($k)) then
            ($other[$k]) as $t
            | if ($t | type) != "string" then error("question \($i + 1): a typed answer is text")
              else ($t | clean) as $c
              | if ($c | test("\\S") | not) then error("question \($i + 1): the typed answer is empty")
                elif ($c | length) > 2000 then error("question \($i + 1): the typed answer is \($c | length) characters; at most 2000")
                else . + {($qs[$i].question): $c} end end
          else
        ($picks[$k]) as $a
        | [$qs[$i].options[].label] as $labels
        | (if ($a | type) != "string" then []
           elif $qs[$i].multiSelect != true then [$a]
           elif any($labels[]; . == $a) then [$a]
           else ($a | split(",") | cuts($labels)) as $c
             | if ($c | length) > 1 then error("question \($i + 1): \"\($a)\" is ambiguous — its labels contain commas and it splits into known labels \($c | length) ways (\($c | map(map("\"" + . + "\"") | join(" + ")) | join(" | "))), so no one reading can be chosen") else ($c[0] // []) end
           end) as $parts
        | if ($parts | length) == 0 or any($parts[]; . as $p | ($labels | index($p)) == null)
          then error("question \($i + 1): \"\($a)\" is not one of its options\(if $qs[$i].multiSelect == true then " (multiSelect: comma-joined labels)" else "" end)")
          else . end
        | . + {($qs[$i].question): ($parts | join(","))} end)' "$1" 2>&1
}

# _lanes_typed_questions <question_file> <input JSON> — the question texts the input answered with a typed
# answer (`other`), as a JSON array ([] when none); run only after _lanes_validate_answers accepted it.
_lanes_typed_questions() {
  jq -c --argjson in "$2" '.questions as $qs | [($in.other // {}) | keys[] | tonumber | $qs[.].question]' "$1" 2>/dev/null || printf '[]'
}

# _lanes_dismiss_selection <question_file> <input JSON> — the picks of an AUT-DISMISS `Fix selected on this PR`
# answer (card #243, 2026-12-18: that label sent with no draft numbers made the lane ask again). Prints `null` when
# no question of the call is answered with that exact label, else {picks: [<draft numbers, ascending, unique>],
# drafts: [<the asked draft paths, in the question's 1..n order>]}; fails (exit 1) with the refusal text. Run only
# after _lanes_validate_answers accepted the input. The picks are the input's `selection` (a non-empty array of
# whole numbers 1..n), else a numbers-only `note` (`1, 3` — the form Loomwright Studio's D152 sends; digits,
# commas and whitespace only); neither ⇒ refused, so no Fix selected without picks reaches the lane. n and the draft
# list are read from the lane driver's OWN pending ask (`<lane>/.supervisor/automate/<run_id>.next-step.json`
# `pending_text`, gate AUT-DISMISS, `questions[0].drafts`), never from the question text the lane session wrote:
# an unreadable or other pending ask refuses (fail CLOSED — a pick that cannot be checked is not taken).
# A `selection` on an answer that picks no `Fix selected on this PR` is refused too.
_lanes_dismiss_selection() {
  local qf="$1" in="$2" sc="$LN_DIR/.supervisor/automate/$LN_RUN.next-step.json" hit drafts out
  hit="$(jq -r --argjson in "$2" '[.questions | to_entries[] | select((($in.answers // {})[.key | tostring]) == "Fix selected on this PR") | .key] | length' "$qf" 2>/dev/null)"
  if [ "${hit:-0}" = 0 ]; then
    if jq -e '.selection != null' >/dev/null 2>&1 <<<"$in"; then
      echo "\"selection\" names the drafts of a 'Fix selected on this PR' answer, and this answer picks no 'Fix selected on this PR'"; return 1
    fi
    printf 'null'; return 0
  fi
  drafts="$(jq -c '(.pending_text // "" | fromjson? // {}) | select(.gate == "AUT-DISMISS") | .questions[0].drafts
      | select(type == "array" and length >= 2 and all(.[]; type == "string"))' "$sc" 2>/dev/null)"
  [ -n "$drafts" ] || { echo "'Fix selected on this PR': the lane's pending AUT-DISMISS draft list cannot be read ($(basename "$sc")), so the picks cannot be checked"; return 1; }
  out="$(jq -n -c --argjson in "$in" --argjson d "$drafts" '
    ($d | length) as $n
    | (if $in.selection != null then
         $in.selection as $s
         | if ($s | type) != "array" or ($s | length) == 0
              or any($s[]; type != "number" or . != floor or . < 1 or . > $n)
           then error("\"selection\" is a non-empty array of the draft numbers to fix, each 1..\($n)") else $s end
       elif ($in.note | type) == "string" and ($in.note | test("^[0-9,\\s]+$")) and ($in.note | test("[0-9]")) then
         [$in.note | scan("[0-9]+") | tonumber] as $s
         | if any($s[]; . < 1 or . > $n) then error("the note names a draft outside 1..\($n): \($in.note)") else $s end
       else error("'"'"'Fix selected on this PR'"'"' needs the draft numbers to fix (1..\($n)): --selection \"1,3\", or \"selection\": [1, 3] in the answer JSON") end)
    | {picks: unique, drafts: $d}' 2>&1)" || { sed -E 's/^jq: error \(at [^)]*\): //' <<<"$out"; return 1; }
  printf '%s' "$out"
}

# _lanes_answer_parked <tool_use_id> — 0 when the lane's last result parked on exactly that deferred
# question (prints it), else prints the refusal reason and returns 1.
_lanes_answer_parked() {
  local last; last="$(_lanes_last_result "$LN_LOG")"
  [ "$(jq -r '.stop_reason // empty' <<<"$last" 2>/dev/null)" = "tool_deferred" ] || { echo "$LN_LANE did not park on a question"; return 1; }
  [ "$(jq -r '.deferred_tool_use.id // empty' <<<"$last" 2>/dev/null)" = "$1" ] || { echo "$LN_LANE is parked on another question"; return 1; }
  printf '%s' "$last"
}

# _lanes_by_check <who> <verb> — refuses a --answered-by that is not `owner` or 1-48 of letters, digits, space and
# _.,- starting with a letter or digit (scope.sh's and stop-question.sh's rule); empty = nobody said who, accepted
_lanes_by_check() {
  case "$1" in '') return 0 ;; [A-Za-z0-9]*) case "${1// /}" in *[!A-Za-z0-9_.,-]*) ;; *) [ "${#1}" -gt 48 ] || return 0 ;; esac ;; esac
  die "$2: refused — --answered-by '$1': use owner, or 1-48 of letters, digits, space and _.,- starting with a letter or digit"
}

# _lanes_answer_file_write <answer_file> <validated> <note> <via> [<typed>] [<selection>] [<who>] — THE human answer file
# (lane-answer and phase-answer): {answers, note (null when empty), source: "human", via, at}, written atomically;
# returns 1 (nothing left behind) when it cannot be written. <typed> (a JSON array of question texts answered in the
# owner's own words) adds `typed` when it is not empty; <selection> (_lanes_dismiss_selection's object) adds
# `selection` when not null; <who> (--answered-by) adds `answered_by` when somebody said it; with none of them the
# file is byte-for-byte the picked-label shape. `source: "human"` means "not the lane policy", never "the owner".
_lanes_answer_file_write() {
  local af="$1"
  if ! { jq -n --argjson a "$2" --arg note "$3" --arg via "$4" --arg at "$(now_utc)" --argjson typed "${5:-[]}" --argjson sel "${6:-null}" --arg by "${7:-}" \
      '{answers: $a, note: (if $note == "" then null else $note end), source: "human", via: $via, at: $at}
       + (if ($typed | length) > 0 then {typed: $typed} else {} end)
       + (if $sel == null then {} else {selection: $sel} end)
       + (if $by == "" then {} else {answered_by: $by} end)' > "$af.tmp.$$" \
      && mv "$af.tmp.$$" "$af"; }; then
    rm -f "$af.tmp.$$"; return 1
  fi
}

# _lanes_answer_write_resume <id> <validated> <note> <via> <sid> <typed> [<selection>] [<who>] — caller holds the launch lock and
# passed _lanes_gate: writes the lane's answer file, drops any pending copy, resumes the session. The resume
# names only the id and the client: a typed answer reaches the lane as the answer value alone (relay-hook's
# updatedInput.answers), never in a command line or the resume prompt.
_lanes_answer_write_resume() {
  local id="$1" out="$2" note="$3" via="$4" sid="$5" typed="${6:-[]}" sel="${7:-null}" by="${8:-}" af="$LN_INBOX/answers/$1.json" rc
  _lanes_answer_file_write "$af" "$out" "$note" "$via" "$typed" "$sel" "$by" || { _lanes_launch_unlock; die "lane-answer: cannot write the answer file"; }
  rm -f "$(_lanes_pending_file)"
  [ -n "$note" ] && echo "lane-answer: note recorded and delivered to the lane as an annotation (never the decision)"
  [ "$sel" != null ] && echo "lane-answer: Fix selected on this PR — drafts $(jq -r '.picks | map(tostring) | join(", ")' <<<"$sel") recorded for the lane's AUT-DISMISS decision"
  _lanes_spawn "" "$sid" "(resume after answer $id via $via)"; rc=$?
  _lanes_launch_unlock
  [ "$rc" = 0 ] && _lanes_optout_record_once "$via"
  _lanes_arm_answer_check
  return "$rc"
}

# _lanes_answer_input <label> <have_label> <answers_file> <note_file> [<verb>] — the answer JSON lane-answer (both
# forms: a lane question and scope_hold) and phase-answer validate, read ONCE:
# `--answer <label>` ⇒ {"answers":{"0":"<label>"}} (with `--note-file <path>`: its text as "note"), `--answers-file <path>`
# ⇒ that file's JSON, neither ⇒ stdin (the original form, unchanged). The flag forms exist because a host's command gate
# may refuse every pipe, here-string and redirect (Studio, run automate-2026-12-09-005520, events 112425 / 112428): a
# coordinator there could not answer any lane at all. Two sources, or a file that cannot be read, is refused. Sets LN_ANSWER_IN.
_lanes_answer_input() {
  local label="$1" have_label="$2" afile="$3" nfile="$4" verb="${5:-lane-answer}" note
  LN_ANSWER_IN=""
  if [ "$have_label" = 1 ] && [ -n "$afile" ]; then die "$verb: refused — --answer and --answers-file are two answers; pass one"; fi
  if [ -n "$nfile" ] && [ "$have_label" != 1 ]; then die "$verb: refused — --note-file goes with --answer (an --answers-file or stdin answer carries its own \"note\")"; fi
  if [ "$have_label" = 1 ]; then
    [ -n "$label" ] || die "$verb: refused — --answer needs a non-empty label"
    note=""
    if [ -n "$nfile" ]; then
      { [ -f "$nfile" ] && [ -r "$nfile" ]; } || die "$verb: refused — note file unreadable: $nfile"
      note="$(cat "$nfile")"
      [ -n "$note" ] || die "$verb: refused — note file is empty: $nfile (leave --note-file out for no note)"
    fi
    LN_ANSWER_IN="$(jq -n -c --arg l "$label" --arg n "$note" '{answers: {"0": $l}} + (if $n == "" then {} else {note: $n} end)')" \
      || die "$verb: refused — the answer could not be built"
  elif [ -n "$afile" ]; then
    { [ -f "$afile" ] && [ -r "$afile" ]; } || die "$verb: refused — answers file unreadable: $afile"
    LN_ANSWER_IN="$(cat "$afile")"
  else
    LN_ANSWER_IN="$(cat)"
  fi
}

# AUT-OPTOUT (lane-policy.sh catalog; asked by automate-next-step.sh's optout step) is OWNER-ONLY: lane-answer refuses
# every answer on it without `--answered-by owner` and a typed one, and carries out its `Relaunch with the opt-out` itself —
# the delivering resume IS the relaunch, with LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 in that child's environment only
# (launch.sh LN_OPTOUT_ONCE): never stored, never a `.gate-optout` fact, so a later resume runs without it.
LN_OPTOUT_GATE="AUT-OPTOUT"; LN_OPTOUT_RELAUNCH="Relaunch with the opt-out"
_lanes_optout_q() { jq -e --arg g "$LN_OPTOUT_GATE" 'any(.questions[]?; (.header? // "") == $g)' "$1" >/dev/null 2>&1; }
# _lanes_optout_once <question_file> <answer_json> — 0 when the answer picks Relaunch with the opt-out on the AUT-OPTOUT question
_lanes_optout_once() {
  jq -e --argjson in "$2" --arg g "$LN_OPTOUT_GATE" --arg l "$LN_OPTOUT_RELAUNCH" '[.questions | to_entries[]
      | select((.value.header? // "") == $g) | .key | tostring] as $ks
    | any($ks[]; (($in.answers // {})[.] // "" | tostring | sub(" *\\(Recommended\\)$"; "")) == $l)' "$1" >/dev/null 2>&1
}
# _lanes_optout_check <question_file> <answer_json> <by> — the owner-only refusals; sets LN_OPTOUT_ONCE
_lanes_optout_check() {
  LN_OPTOUT_ONCE=0
  _lanes_optout_q "$1" || return 0
  [ -n "$3" ] || die "lane-answer: refused — $LN_OPTOUT_GATE is owner-only, and this answer does not say who chose: add --answered-by owner when the owner chose; nothing written"
  [ "$3" = owner ] || die "lane-answer: refused — $LN_OPTOUT_GATE is owner-only: no one but the owner answers it (--answered-by '$3'); nothing written"
  jq -e '.other == null' >/dev/null 2>&1 <<<"$2" || die "lane-answer: refused — $LN_OPTOUT_GATE takes one of its own labels, never a typed answer; nothing written"
  if _lanes_optout_once "$1" "$2"; then
    [ "$LN_WITHOUT_OPTOUT" != 1 ] || die "lane-answer: refused — $LN_OPTOUT_RELAUNCH and --without-gate-optout contradict each other; pass one"
    LN_OPTOUT_ONCE=1
  fi
}
# _lanes_optout_record_once <via> — after a spawn that carried the one-launch grant: ONE coordinator run file line
_lanes_optout_record_once() {
  [ "$LN_OPTOUT_ONCE" = 1 ] || return 0
  echo "lane-answer: $LN_LANE relaunched once with the test-integrity guard's opt-out set in that process only (owner answered $LN_OPTOUT_GATE: $LN_OPTOUT_RELAUNCH); not stored — a later resume runs without it"
  bash "$HELPERS" progress-append "$LN_PRIMARY/.supervisor/automate/$LN_PARENT.md" \
    "$(now_utc) gate opt-out: $LN_LANE relaunched once with the opt-out (owner answered $LN_OPTOUT_GATE via $1); not stored — a later resume runs without it" >/dev/null 2>&1 </dev/null \
    || echo "lane-answer: the gate opt-out line was not written to the coordinator run file (progress-append failed)"
}

lanes_answer() {
  local dir="" id="" owner="" via=cli by="" byset=0 deliver=0 alabel="" ahave=0 afile="" nfile="" selflag="" selhave=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --owner-command) _lanes_need "$#" lane-answer "$1"; owner="$2"; shift 2 ;;
      --answer) _lanes_need "$#" lane-answer "$1"; alabel="$2"; ahave=1; shift 2 ;;
      --answers-file) _lanes_need "$#" lane-answer "$1"; [ -n "$2" ] || die "lane-answer: refused — --answers-file needs a path"; afile="$2"; shift 2 ;;
      --note-file) _lanes_need "$#" lane-answer "$1"; [ -n "$2" ] || die "lane-answer: refused — --note-file needs a path"; nfile="$2"; shift 2 ;;
      --selection) _lanes_need "$#" lane-answer "$1"; selflag="$2"; selhave=1; shift 2 ;;
      --via) _lanes_need "$#" lane-answer "$1"; via="${2:-cli}"; shift 2 ;;
      --answered-by) _lanes_need "$#" lane-answer "$1"; [ -n "$2" ] || die "lane-answer: refused — --answered-by needs a name"; by="$2"; byset=1; shift 2 ;;
      --deliver-pending) deliver=1; shift ;;
      --without-gate-optout) LN_WITHOUT_OPTOUT=1; shift ;;
      *) if [ -z "$dir" ]; then dir="$1"; elif [ -z "$id" ]; then id="$1"; else die "lane-answer: unexpected argument '$1'"; fi; shift ;;
    esac
  done
  _lane_ctx "$dir" || die "lane-answer: not a lane: ${dir:-<none>}"
  { [ "$byset" = 0 ] || [ "$deliver" = 0 ]; } || die "lane-answer: refused — --deliver-pending takes no --answered-by (the kept answer holds who gave it)"
  if [ "$deliver" = 1 ]; then
    [ -z "$id" ] || die "lane-answer: --deliver-pending takes no tool_use_id (it delivers the stored one)"
    { [ "$ahave" = 0 ] && [ "$selhave" = 0 ] && [ -z "$afile$nfile" ]; } || die "lane-answer: --deliver-pending takes no answer (it delivers the stored one)"
    _lanes_deliver_pending "$owner"; return $?
  fi
  # `scope_hold` is the id `lane-status --inbox` gives a lane held at the scope re-gate: the owner's answer there is a
  # scope decision (scope.sh _lanes_scope_answer), never an answer file written into the lane
  # --selection: the draft numbers of an AUT-DISMISS `Fix selected on this PR` answer, beside --answer (an --answers-file
  # or stdin answer carries its own "selection"); never on a scope decision
  if [ "$selhave" = 1 ]; then
    case "$id" in scope_hold|no_pr_stop) die "lane-answer: refused — --selection names AUT-DISMISS draft numbers; a $id answer takes none" ;; esac
    [ "$ahave" = 1 ] || die "lane-answer: refused — --selection goes with --answer (an --answers-file or stdin answer carries its own \"selection\")"
    case "$selflag" in *[0-9]*) ;; *) die "lane-answer: refused — --selection needs draft numbers, e.g. --selection \"1,3\"" ;; esac
    case "$selflag" in *[!0-9,[:space:]]*) die "lane-answer: refused — --selection is draft numbers separated by commas or spaces, e.g. \"1,3\" (got '$selflag')" ;; esac
  fi
  if [ "$id" = scope_hold ]; then _lanes_answer_input "$alabel" "$ahave" "$afile" "$nfile"; _lanes_scope_answer "$owner" "$via" "$by"; return $?; fi
  # `no_pr_stop`: a lane that stopped with no PR, answered Defer or Drop (stop-question.sh); --answered-by only as given
  if [ "$id" = no_pr_stop ]; then
    _lanes_answer_input "$alabel" "$ahave" "$afile" "$nfile"; _lanes_stop_answer "$owner" "$via" "$by"; return $?
  fi
  _lanes_by_check "$by" lane-answer
  case "$id" in ''|*[!A-Za-z0-9_-]*) die "lane-answer: bad tool_use_id '$id'" ;; esac
  local qf="$LN_INBOX/questions/$id.json" af="$LN_INBOX/answers/$id.json" last in out rc pf sup
  if sup="$(_lanes_superseded_msg "$LN_INBOX" "$id")"; then die "lane-answer: refused — $sup"; fi
  [ -s "$qf" ] || die "lane-answer: refused — no recorded question $id"
  [ -e "$af" ] && die "lane-answer: refused — $id already answered"
  last="$(_lanes_answer_parked "$id")" || die "lane-answer: refused — $last"
  # read only after every id / state refusal, as stdin always was: a bad or stale id fails fast, never waits on stdin
  _lanes_answer_input "$alabel" "$ahave" "$afile" "$nfile"; in="$LN_ANSWER_IN"
  jq -e 'type == "object"' >/dev/null 2>&1 <<<"$in" || die "lane-answer: refused — answers are not a JSON object"
  if [ "$selhave" = 1 ]; then
    in="$(jq -c --arg s "$selflag" '. + {selection: [$s | scan("[0-9]+") | tonumber]}' <<<"$in")" || die "lane-answer: refused — the selection could not be built"
  fi
  out="$(_lanes_validate_answers "$qf" "$in" typed)" || die "lane-answer: refused — $(sed -E 's/^jq: error \(at [^)]*\): //' <<<"$out")"
  local sel; sel="$(_lanes_dismiss_selection "$qf" "$in")" || die "lane-answer: refused — $sel"
  local typed; typed="$(_lanes_typed_questions "$qf" "$in")"
  _lanes_optout_check "$qf" "$in" "$by"
  local sid; sid="$(jq -r '.session_id // empty' <<<"$last")"; [ -n "$sid" ] || sid="$(_lanes_session_id)"
  [ -n "$sid" ] || die "lane-answer: refused — no session id to resume"
  local note; note="$(jq -r '.note // ""' <<<"$in")"
  # authority + admission BEFORE the answer is written into the lane, so a refused resume leaves
  # nothing half-written there; under the launch lock, so an overlapping answer sees it answered.
  _lanes_launch_lock || die "lane-answer: refused — $LN_LANE — $LN_LOCK_WHY"
  if [ -e "$af" ]; then _lanes_launch_unlock; die "lane-answer: refused — $id already answered"; fi
  _lanes_gate "$owner" 1; rc=$?
  if [ "$rc" = 4 ] || { [ "$rc" = 3 ] && [ "$LN_GATE_OPTOUT_BLOCKED" = 1 ]; }; then
    # HELD (admission) or BLOCKED on a missing gate opt-out: keep the VALIDATED answer coordinator-side
    # — never the owner command — so the owner's answer is not lost while the resume waits.
    pf="$(_lanes_pending_file)"; case "$via" in *[!A-Za-z0-9_.-]*) via=cli ;; esac
    if jq -n -c --arg lane "$LN_LANE" --arg id "$id" --argjson a "$(jq -c '.answers' <<<"$in")" --arg note "$note" \
        --arg via "$via" --arg at "$(now_utc)" --argjson o "$(jq -c '.other' <<<"$in")" --argjson sel "$sel" --arg by "$by" \
        '{schema_version: 1, lane: $lane, tool_use_id: $id, answers: $a, note: (if $note == "" then null else $note end), via: $via, held_at: $at}
         + (if $o == null then {} else {other: $o} end) + (if $sel == null then {} else {selection: $sel.picks} end)
         + (if $by == "" then {} else {answered_by: $by} end)' \
        > "$pf.tmp.$$" 2>/dev/null && mv "$pf.tmp.$$" "$pf"; then
      if [ "$rc" = 3 ]; then
        echo "lane-answer: answer kept pending ($(basename "$pf")) — $LN_LANE reads answer_pending; deliver it with the opt-out set, or with --without-gate-optout (lane-answer <lane_dir> --deliver-pending --owner-command '<cmd>' [--without-gate-optout])"
      else
        echo "lane-answer: answer kept pending ($(basename "$pf")) — $LN_LANE reads answer_pending; the next /automate --resume poll delivers it (lane-answer <lane_dir> --deliver-pending --owner-command '<cmd>')"
      fi
    else
      rm -f "$pf.tmp.$$"; echo "lane-answer: answer NOT kept — cannot write $(basename "$pf"); re-send it at the next poll"
    fi
    _lanes_launch_unlock; _lanes_arm_answer_check; return "$rc"
  fi
  [ "$rc" = 0 ] || { _lanes_launch_unlock; return "$rc"; }
  _lanes_answer_write_resume "$id" "$out" "$note" "$via" "$sid" "$typed" "$sel" "$by"
}

# _lanes_deliver_pending <owner_cmd> — the delivery form (see lanes_answer). Nothing is written into
# the lane before every re-check and the full _lanes_gate pass.
_lanes_deliver_pending() {
  local owner="$1" pf id qf af last in out sid note via rc sup by
  pf="$(_lanes_pending_file)"
  [ -s "$pf" ] || die "lane-answer: refused — no pending answer for $LN_LANE ($(basename "$pf"))"
  _discard() { rm -f "$pf"; die "lane-answer: refused — the pending answer for $LN_LANE no longer matches ($1); discarded — the question is shown again"; }
  id="$(jq -r '.tool_use_id // empty' "$pf" 2>/dev/null)"
  case "$id" in ''|*[!A-Za-z0-9_-]*) _discard "bad tool_use_id" ;; esac
  [ "$(jq -r '.lane // empty' "$pf" 2>/dev/null)" = "$LN_LANE" ] || _discard "recorded for another lane"
  qf="$LN_INBOX/questions/$id.json"; af="$LN_INBOX/answers/$id.json"
  if sup="$(_lanes_superseded_msg "$LN_INBOX" "$id")"; then _discard "$sup"; fi
  [ -s "$qf" ] || _discard "no recorded question $id"
  [ -e "$af" ] && _discard "$id already answered"
  last="$(_lanes_answer_parked "$id")" || _discard "$last"
  in="$(jq -c '{answers: .answers, note: .note} + (if .other == null then {} else {other: .other} end)
      + (if .selection == null then {} else {selection: .selection} end)' "$pf" 2>/dev/null)" || _discard "pending file unreadable"
  out="$(_lanes_validate_answers "$qf" "$in" typed)" || _discard "$(sed -E 's/^jq: error \(at [^)]*\): //' <<<"$out")"
  local sel; sel="$(_lanes_dismiss_selection "$qf" "$in")" || _discard "$sel"
  note="$(jq -r '.note // ""' <<<"$in")"; via="$(jq -r '.via // "cli"' "$pf")"; case "$via" in ''|*[!A-Za-z0-9_.-]*) via=cli ;; esac
  by="$(jq -r '.answered_by // "" | tostring' "$pf")"; ( _lanes_by_check "$by" lane-answer ) >/dev/null 2>&1 || by=""
  # the pending answer's own pick decides the one-launch grant again (a held AUT-OPTOUT relaunch is delivered with it);
  # one kept with no word of who gave it is asked again: that gate is the owner's alone
  [ "$by" = owner ] || ! _lanes_optout_q "$qf" || _discard "$LN_OPTOUT_GATE is owner-only and the kept answer does not say the owner gave it"
  _lanes_optout_check "$qf" "$in" "$by"
  sid="$(jq -r '.session_id // empty' <<<"$last")"; [ -n "$sid" ] || sid="$(_lanes_session_id)"
  [ -n "$sid" ] || die "lane-answer: refused — no session id to resume"
  _lanes_launch_lock || die "lane-answer: refused — $LN_LANE — $LN_LOCK_WHY"
  if [ -e "$af" ]; then _lanes_launch_unlock; _discard "$id already answered"; fi
  _lanes_gate "$owner" 1; rc=$?
  if [ "$rc" != 0 ]; then
    _lanes_launch_unlock
    echo "lane-answer: pending answer kept for $LN_LANE — not delivered"
    return "$rc"
  fi
  _lanes_answer_write_resume "$id" "$out" "$note" "$via (delivered pending)" "$sid" "$(_lanes_typed_questions "$qf" "$in")" "$sel" "$by"
}

