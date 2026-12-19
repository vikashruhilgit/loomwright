#!/usr/bin/env bash
# gate-ruleset-bypass.sh — sourced library, read by automate-helpers.sh `gate-eval` condition 4 ONLY
# (the --auto-merge gate). It judges every ruleset the gate relies on by that ruleset's own detail,
# and names who can get around the base branch's protection.
#
# WHY a separate module: required-checks-rulesets.sh is shared with drain-gh-read.sh and
# wait-for-checks.sh, which never need a ruleset's detail, a bypass judgement or the ruleset_id
# refusal. The gate hands this module the raw rule array that library already read (RSR_RULES), so
# there is no second rules/branches read.
#
# This module returns state in RSB_* variables and prints only `FLAG: bypass_actor <name>` lines
# (stderr, rsb_emit_flags). It never prints a verdict: gate_eval() owns every park line and the
# order they are checked in.
#
# GitHub reads (both GET, both read-only):
#   repos/<o>/<r>/rules/branches/<base>  — every rule carries the `ruleset_id` it came from
#   repos/<o>/<r>/rulesets/<id>          — `enforcement` (active | evaluate | disabled) and
#                                          `bypass_actors` (returned only to callers with write
#                                          access to the ruleset; a missing list is never read as [])
#   REST docs: https://docs.github.com/rest/repos/rules#get-rules-for-a-branch and
#   https://docs.github.com/rest/repos/rules#get-a-repository-ruleset
#
# RSB_COPILOT_APP_IDS — GitHub App ids shown as `copilot:<mode>` instead of `Integration:<id>:<mode>`.
#   Source: `gh api /apps/copilot-swe-agent` (https://api.github.com/apps/copilot-swe-agent),
#   read 2026-12-19: id 1143301. The label is cosmetic: every Integration is judged the same.
RSB_COPILOT_APP_IDS="1143301"

# rsb_judge <gh_bin> <jq_bin> <owner> <repo> <rules_json> <classic_json> <classic_enforceable>
#   <rules_json>          the rule array rulesets_required_read slurped (RSR_RULES; "[]" when none)
#   <classic_json>        the classic protection body when that read succeeded, else ""
#   <classic_enforceable> "true" when classic protection alone is enforceable
#   Always returns 0. Sets:
#     RSB_STATE        ok                — judged; read the fields below
#                      rules_invalid     — a rule without a positive integer ruleset_id, a rule array
#                                          that is not an array of objects, a counted
#                                          required_status_checks rule whose list is not an array of
#                                          objects each with a non-empty string `context`, or a
#                                          judgement that failed
#                      bypass_unreadable — a ruleset the gate would rely on has a detail read that failed,
#                                          is not a JSON object, has no `enforcement`, or (when its
#                                          enforcement is active) has no `bypass_actors` array; or
#                                          classic protection is enforceable and its present
#                                          bypass_pull_request_allowances is not an object whose
#                                          users / teams / apps are each absent, null or an array
#                                          of objects (a malformed list is never read as empty)
#     RSB_ENFORCEABLE  true when a COUNTED rule enforces: its ruleset's detail reads `enforcement:
#                      active` and it is a pull_request rule with required_approving_review_count >= 1
#                      or a required_status_checks rule naming >= 1 context
#     RSB_CONTEXTS     JSON array (unique) of the contexts of counted required_status_checks rules
#     RSB_PARK         the first 3 non-human actors that can bypass relied-on protection outside a
#                      pull request, joined by "; " (empty = none)
#     RSB_FLAGS        newline-separated names to flag: human actors (any mode), any actor in
#                      pull_request mode, and `unreadable:<id>` for a ruleset that is not relied on
#                      whose detail could not be read
#     RSB_UNREADABLE   the relied-on ruleset ids whose detail could not be read (space-separated)
#   A ruleset WOULD be relied on when one of its rules would count were the ruleset active; its
#   detail read decides: unknown enforcement ⇒ bypass_unreadable; enforcement active ⇒ relied on
#   (its rules count and its bypass_actors are judged; no list ⇒ bypass_unreadable); evaluate or
#   disabled ⇒ not counted, its bypass list is not judged (a list it does not carry is flagged).
#   Classic protection, when enforceable, adds `enforce_admins.enabled: false` as
#   RepositoryAdmin:admins:always and its bypass_pull_request_allowances users / teams / apps as
#   User:<login>:pull_request, Team:<slug>:pull_request and App:<slug>:always.
#   Names: <actor_type>:<actor_id or name>:<bypass_mode>. Human actor types are OrganizationAdmin,
#   RepositoryRole, Team and User (plus classic admins and user / team allowances); every other
#   type — Integration, DeployKey, a classic app allowance, an unknown type — is non-human, and a
#   non-human actor whose bypass_mode is not pull_request (always, exempt, or anything
#   unrecognised) goes into RSB_PARK.
rsb_judge() {
  local gh="$1" jqb="$2" owner="$3" repo="$4" rules="${5:-[]}" classic="${6:-}" classic_enf="${7:-false}"
  local ids id out rc details='{}' d judged rules_ok shape_bad
  RSB_STATE=rules_invalid; RSB_ENFORCEABLE=false; RSB_CONTEXTS='[]'; RSB_PARK=''; RSB_FLAGS=''; RSB_UNREADABLE=''
  [ -n "$classic" ] && printf '%s' "$classic" | "$jqb" -e 'type == "object"' >/dev/null 2>&1 || classic='{}'
  [ "$classic_enf" = "true" ] || classic_enf=false
  rules_ok="$(printf '%s' "$rules" | "$jqb" -r '
    if type == "array" and all(.[]; type == "object" and (.ruleset_id | type) == "number"
                                and (.ruleset_id | floor) == .ruleset_id and .ruleset_id > 0)
    then "ok" else "bad" end' 2>/dev/null)" || rules_ok=""
  if [ "$rules_ok" = "ok" ]; then
    ids="$(printf '%s' "$rules" | "$jqb" -r '[.[].ruleset_id] | unique | .[] | tostring' 2>/dev/null)" || rules_ok=""
  fi
  if [ "$rules_ok" = "ok" ]; then
    for id in $ids; do
      case "$id" in ''|*[!0-9]*) rules_ok=""; break ;; esac
      rc=0
      out="$("$gh" api --method GET "repos/$owner/$repo/rulesets/$id" 2>/dev/null </dev/null)" || rc=$?
      d="null"
      if [ "$rc" -eq 0 ]; then
        d="$(printf '%s' "$out" | "$jqb" -c '
          if type == "object" then
            { enforcement: (if (.enforcement | type) == "string" then .enforcement else null end),
              bypass: (if (.bypass_actors | type) == "array" and all(.bypass_actors[]; type == "object")
                       then .bypass_actors else null end) }
          else null end' 2>/dev/null)" || d="null"
        [ -n "$d" ] || d="null"
      fi
      details="$(printf '%s' "$details" | "$jqb" -c --arg id "$id" --argjson d "$d" '. + {($id): $d}' 2>/dev/null)" \
        || { rules_ok=""; break; }
    done
  fi
  # A bad rule array is judged as no rules, so the classic flags still print; the state says why.
  [ "$rules_ok" = "ok" ] || { rules='[]'; details='{}'; }
  judged="$(printf '%s' "$rules" | "$jqb" -c --argjson det "$details" --argjson classic "$classic" \
      --arg cenf "$classic_enf" --arg copilot " $RSB_COPILOT_APP_IDS " '
    def ctxs: [ (.parameters.required_status_checks // [])[] | objects | .context | strings | select(length > 0) ];
    # A counted required_status_checks rule must name its checks as an array of objects, each with a non-empty
    # string `context`: ctxs above would drop a malformed entry, and a dropped check is one condition 5 never waits on.
    def ctxs_ok: (.parameters | if type == "object" then .required_status_checks else null end) as $l
                 | ($l | type) == "array" and all($l[]; type == "object" and (.context | type) == "string"
                                                        and (.context | length) > 0);
    def list_ok: . == null or (type == "array" and all(.[]; type == "object"));
    def qual: (.type == "pull_request"
                and (((.parameters.required_approving_review_count // 0) | type) == "number")
                and ((.parameters.required_approving_review_count // 0) >= 1))
              or (.type == "required_status_checks" and (ctxs | length) > 0);
    def clean: tostring | gsub("[[:cntrl:]; ]"; "_");
    def uniq: reduce .[] as $x ([]; if index([$x]) then . else . + [$x] end);
    def human($t): $t == "OrganizationAdmin" or $t == "RepositoryRole" or $t == "Team" or $t == "User";
    def actor:
      ((.actor_type // "unknown") | clean) as $t
      | ((.bypass_mode // "unknown") | clean) as $m
      | ((.actor_id // .actor_name // .name // "none") | clean) as $i
      | { name: (if $t == "Integration" and ($copilot | contains(" " + $i + " ")) then "copilot:" + $m
                 else $t + ":" + $i + ":" + $m end),
          park: ((human($t) | not) and $m != "pull_request") };
    . as $rules
    | ([ $rules[] | (.ruleset_id | tostring) ] | uniq) as $all
    | ([ $rules[] | select(qual) | (.ruleset_id | tostring) ] | uniq) as $cand
    | [ $cand[] | select(($det[.] == null) or ($det[.].enforcement == null)
                         or ($det[.].enforcement == "active" and $det[.].bypass == null)) ] as $unread
    | [ $cand[] | select($det[.] != null and $det[.].enforcement == "active" and $det[.].bypass != null) ] as $relied
    | [ $all[] | . as $id
              | select(($cand | index([$id])) == null or ($det[$id] != null and $det[$id].enforcement != null
                                                           and $det[$id].enforcement != "active"))
              | select(($det[$id] == null) or ($det[$id].enforcement == null) or ($det[$id].bypass == null))
              | "unreadable:" + $id ] as $unflag
    | [ $rules[] | select(($det[(.ruleset_id | tostring)] // {}).enforcement == "active") ] as $counted
    | ($classic.required_pull_request_reviews | if type == "object" then .bypass_pull_request_allowances else null end) as $araw
    | (if ($araw | type) == "object" then $araw else {} end) as $a
    | ( [ $relied[] as $id | $det[$id].bypass[] | actor ]
        + ( if $cenf == "true" then
              ( if ($classic.enforce_admins | type) == "object" and $classic.enforce_admins.enabled == false
                then [ { name: "RepositoryAdmin:admins:always", park: false } ] else [] end )
              + [ ( (($a.users // []) | arrays)[] | objects | { name: ("User:" + ((.login // "none") | clean) + ":pull_request"), park: false } ),
                    ( (($a.teams // []) | arrays)[] | objects | { name: ("Team:" + ((.slug // "none") | clean) + ":pull_request"), park: false } ),
                    ( (($a.apps  // []) | arrays)[] | objects | { name: ("App:" + ((.slug // "none") | clean) + ":always"), park: true } ) ]
            else [] end ) ) as $actors
    | { enforceable: any($counted[]; qual),
        contexts: ([ $counted[] | select(.type == "required_status_checks") | ctxs[] ] | unique),
        park: ([ $actors[] | select(.park) | .name ] | uniq),
        flags: ([ ($actors[] | select(.park | not) | .name), $unflag[] ] | uniq),
        unreadable: $unread,
        rules_bad: any($counted[]; .type == "required_status_checks" and (ctxs_ok | not)),
        classic_bad: ($cenf == "true" and $araw != null
                      and (($araw | type) != "object"
                           or any($araw.users, $araw.teams, $araw.apps; list_ok | not))) }' 2>/dev/null)" || judged=""
  # The caller runs under `set -e`: every read below fails into rules_invalid, never a crash.
  if [ -z "$judged" ]; then RSB_STATE=rules_invalid; return 0; fi
  RSB_ENFORCEABLE="$(printf '%s' "$judged" | "$jqb" -r '.enforceable' 2>/dev/null)" \
    && RSB_CONTEXTS="$(printf '%s' "$judged" | "$jqb" -c '.contexts' 2>/dev/null)" \
    && RSB_PARK="$(printf '%s' "$judged" | "$jqb" -r '.park[:3] | join("; ")' 2>/dev/null)" \
    && RSB_FLAGS="$(printf '%s' "$judged" | "$jqb" -r '.flags[]' 2>/dev/null)" \
    && RSB_UNREADABLE="$(printf '%s' "$judged" | "$jqb" -r '.unreadable | join(" ")' 2>/dev/null)" \
    && shape_bad="$(printf '%s' "$judged" | "$jqb" -r '"\(.rules_bad) \(.classic_bad)"' 2>/dev/null)" \
    || { RSB_STATE=rules_invalid; RSB_ENFORCEABLE=false; RSB_CONTEXTS='[]'; RSB_PARK=''; RSB_FLAGS=''; RSB_UNREADABLE=''; return 0; }
  [ "$RSB_ENFORCEABLE" = "true" ] || RSB_ENFORCEABLE=false
  [ -n "$RSB_CONTEXTS" ] || RSB_CONTEXTS='[]'
  if [ "$rules_ok" != "ok" ] || [ "${shape_bad%% *}" != "false" ]; then RSB_STATE=rules_invalid
  elif [ -n "$RSB_UNREADABLE" ] || [ "${shape_bad#* }" != "false" ]; then RSB_STATE=bypass_unreadable
  else RSB_STATE=ok; fi
  return 0
}

# rsb_emit_flags — print each RSB_FLAGS name as one `FLAG: bypass_actor <name>` line on stderr
# (never stdout: the gate's stdout is exactly its verdict). Always returns 0.
rsb_emit_flags() {
  local n
  while IFS= read -r n; do
    [ -n "$n" ] && printf 'FLAG: bypass_actor %s\n' "$n" >&2
  done <<RSBFLAGS
${RSB_FLAGS:-}
RSBFLAGS
  return 0
}
