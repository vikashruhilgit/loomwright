#!/usr/bin/env bash
# pr-claim.sh — Loomwright's one implementation of the PR claim contract, loomwright-orca
# docs/CLAIM.md v1 (reference implementation: loomwright-orca src/claim.ts). A claim says "one
# automation is working this PR; everyone else keep off": one issue comment on the PR carrying
#
#   <!-- loomwright-claim v1 holder=<id> kind=loomwright lease_until=<ISO, second precision, Z> -->
#
# plus the `loomwright:claimed` label (search only — never decided from). The Orca bots and the
# claim-guard hook read these markers, so every rule below must match the reference exactly; the
# parity fixture fixtures/pr-claim-contract-v1.json pins the strings and regexes.
#
# USAGE:
#   pr-claim.sh take          <pr_url> [--holder <id>]   take, or renew a live claim of ours
#   pr-claim.sh renew         <pr_url> [--holder <id>]   renew a LIVE claim of ours (never revives)
#   pr-claim.sh renew-if-due  <pr_url> [--holder <id>]   renew only when under half the lease remains
#   pr-claim.sh assert        <pr_url> [--holder <id>]   0 only when we hold it with >= 5 min left
#   pr-claim.sh release       <pr_url> [--holder <id>]   delete our markers (fail-SAFE, always 0)
#   pr-claim.sh release       <pr_url> --parked [--reason <text>] [--holder <id>]
#                                                        the park: hand the claim to the merge bot,
#                                                        label, send the handoff (PARK below)
#   pr-claim.sh holder        [--holder <id>] [--run-id <id>]   print the resolved holder id
#   pr-claim.sh session-check <holder>                   0 iff $LOOMWRIGHT_CLAIM_HOLDER is <holder>
#   pr-claim.sh scope         <pr_url>                   print in_scope or skipped reason=… (SCOPE)
#   pr-claim.sh seams                                    print the park's setting NAMES (SEAMS), no call
#   pr-claim.sh probe-url     <checkout>                 print the scope probe URL of its origin (PROBE)
#   pr-claim.sh guard         [--root <checkout>]        is a claim-guard watching this session? (GUARD)
#   <pr_url> is https://github.com/<owner>/<repo>/pull/<n>.
#
# HOLDER: --holder <id>, else $LOOMWRIGHT_CLAIM_HOLDER, else (`holder` only, with --run-id) the
# generated `loomwright@<host>/<run-id>`. An explicit value must start with `loomwright@` and match
# HOLDER_RE ^[A-Za-z0-9._:@/+-]{1,100}$, else exit 2 — refused, never rewritten. The holder lives
# in the SESSION env: there is no command-prefix form, and nothing this script prints carries one.
#
# SCOPE (fail-OPEN, no GitHub call): a repo whose owner is not in LOOMWRIGHT_CLAIM_OWNERS (comma or
# space separated, case-insensitive; unset or blank = vikashruhilgit, the knob claim-guard reads), or
# no gh binary (${LOOMWRIGHT_GH_BIN:-gh}) ⇒ `skipped reason=out_of_scope|gh_unavailable`, exit 0.
# The scope check runs BEFORE holder and lease validation, so an out-of-scope call is a total no-op.
# `scope <pr_url>` is that same check and nothing else: in scope with gh present it prints `in_scope`;
# otherwise the `skipped reason=…` line above; exit 0 either way, a bad <pr_url> exits 2. It makes no
# GitHub call and validates no holder or lease, so a caller asks it instead of copying the owner rule.
#
# OUTPUT (one stdout line) and EXIT:
#   0   taken holder= lease_until= comment=  | renewed … | not_due … | asserted … | released … |
#       skipped reason=…  | in_scope (scope) | <holder id> (holder) | nothing (session-check match)
#   2   usage: bad arguments, bad pr_url, invalid holder, LOOMWRIGHT_CLAIM_LEASE_MIN outside 10–120
#   10  held holder=<theirs> kind= lease_until= [reason=lost-race]   (someone else holds it)
#   11  expired | not_held | expiring   (no live claim of ours: take again)
#   12  unreadable reason=<first error line>   (in scope, a read/write failed: fail CLOSED)
#   13  session_mismatch session=<value|unset> holder=<holder>
#   1   probe-url only: the checkout has no GitHub origin (nothing printed)
# `release` exits 0 on every path (lease expiry frees the PR if it fails); its failures print
# `release_failed reason=…`. Label add/remove failures never undo a take: they are reported as
# `claimed_label=add_failed` / `parked_label=remove_failed` on the result line and on stderr.
#
# LEASE: LOOMWRIGHT_CLAIM_LEASE_MIN, default 60, 10–120 accepted (CLAIM.md's 120-minute soft cap),
# so no marker is ever written with lease_until past now+120 min. Lease arithmetic is epoch seconds
# in jq (now / todate / fromdateiso8601), never `date` flags (BSD and GNU differ). Every lease this
# script writes is `todate` of whole epoch seconds: YYYY-MM-DDTHH:MM:SSZ, UTC, no fraction — the only
# form the reader counts (lease_epoch_strict below).
#
# PARK (`release --parked`, loomwright-orca docs/HANDOFF.md §5; fail-SAFE, exit 0 on every path).
# This is the ONLY code in loomwright/ that runs the Orca send or claim-step.js, or names the Orca
# settings below (test-pr-claim.sh greps for a second place; orca-lib.sh and usage-budget.sh read the
# checkout setting only through the NAME `seams` prints). In order:
#   1. pre-checks, before any write; any of them ⇒ the fallback (5) with handover=skipped:
#      out of scope / no gh (`skipped reason=…` as above, no call at all), LOOMWRIGHT_ORCA_PARK_HANDOFF=0
#      (reason=disabled), "${ORCA_CLI_COMMAND:-orca}" not an executable on `command -v`
#      (orca_unavailable), no checkout / no regular-file claim-step.js / no node / no jq
#      (claim_step_unavailable; with no jq the release cannot read the markers, so it reports
#      release_failed=jq is not installed and the label is still added), the live head
#      (`gh pr view --json headRefOid`) unreadable or not 40 hex (head_unreadable).
#   R. ask the receiver first (loomwright-orca docs/HANDOFF.md §"Receiver readiness"), holder in the
#      CHILD's env, before any GitHub write: `node <checkout>/cli/lib/cli/src/claim-step.js receiver
#      --to <merge bot>` (the same merge bot step 2 names). Only exit 0 accepts (the exit code decides,
#      never `accepting` alone); exit 11 (not_accepting), 20 (receiver_unknown), 2 or any other code
#      (receiver_unavailable) or a watchdog timeout (timeout) ⇒ the receiver fallback (7), no handover.
#   2. hand over, holder in the CHILD's env: `node <checkout>/cli/lib/cli/src/claim-step.js handover
#      --repo <o/r> --pr <n> --to ${LOOMWRIGHT_ORCA_MERGE_BOT:-pr-merge} --lease-minutes 60`. Only exit 0
#      with ONE JSON object whose top-level `ok` is the boolean true is done; anything else is refused.
#      A refusal with exit 11 or 20 and ONE JSON object whose `reason` is `not-accepting` takes the
#      receiver fallback (7) with handover=refused (reason from the same exit-code mapping as step R);
#      every other refusal (held, not-held, lost-race, no parseable answer, a timeout) takes the fallback (5).
#   3. add `loomwright:parked`.
#   4. send: "${ORCA_CLI_COMMAND:-orca}" orchestration send --to bot:<merge bot> --type status
#      --subject "loomwright-handoff <o/r>#<n>" --body-file -   (the loomwright-handoff v1 body on stdin).
#      --type status, never handoff: Orca refuses --type handoff from a dispatched worker, which is how
#      /automate usually runs; the merge bot takes any message whose body starts with
#      `loomwright-handoff v1` as its job, whatever the type (contract decision 2026-11-29, #1035;
#      https://github.com/vikashruhilgit/loomwright-orca/blob/main/docs/HANDOFF.md, status variant:
#      loomwright-orca#13, merged as 5fc2530).
#      ⇒ released parked=added|failed handover=done handoff=sent checkout=<src>
#   5. fallback (refused handover or a pre-check): plain release FIRST, then the label, no send.
#      ⇒ released parked=added|failed handover=refused|skipped handoff=skipped reason=<why> checkout=<src>
#   6. send failed after a done handover: hand back (`handover --holder <merge bot> --to <holder>`),
#      then release (the label is already on).
#      ⇒ released parked=… handover=done handoff=failed reason=<why> restored=true|false checkout=<src>
#   7. receiver fallback (the receiver is not taking work): plain release FIRST, then the label, then ONE
#      status send of the same body to a stand-in: "${ORCA_CLI_COMMAND:-orca}" orchestration send --to
#      bot:<stand-in> --type status --subject "loomwright-handoff <o/r>#<n>" --body-file -. The stand-in
#      is $LOOMWRIGHT_ORCA_MERGE_BOT when set and non-empty (it may be the non-accepting bot itself: a
#      status message moves no claim), else the dev bot when it passes the dev-bot rule below, else none
#      (no send). A failed send is not retried and nothing is handed back (the claim is already free).
#      ⇒ released parked=added|failed handover=skipped|refused handoff=sent|failed|skipped
#        stand_in=<bot|none> reason=<why>[ (<send's first error line>|timeout)] checkout=<src>[ release note]
#      reasons: not_accepting, receiver_unknown, receiver_unavailable, timeout. stand_in= sits before
#      reason=, so the driver's reading of parked=/handover=/handoff=/reason= is unchanged.
# Every claim-step.js call and the send run under a watchdog (LOOMWRIGHT_CLAIM_WATCHDOG_S, default 20 s;
# a background child plus a process-tree kill, no timeout(1): orca-lib.sh's run_watched); a timeout reads
# reason=timeout.
# CHECKOUT (orca-lib.sh's resolve_checkout, given ENV_CHECKOUT_NAME and GUARD_TAG; read-only; never
# written, built, git'd or npm'd): $LOOMWRIGHT_ORCA_CHECKOUT when non-empty
# (checkout=env), else the path before /hooks/claim-guard/ in the one PreToolUse hook command ending
# in `# loomwright-claim-guard` in the Claude Code user settings file under $HOME
# ($LOOMWRIGHT_CLAUDE_SETTINGS overrides the file; checkout=claim_guard); else checkout=none.
# dev-bot: $LOOMWRIGHT_ORCA_DEV_BOT; unset/empty, `none`, failing HOLDER_RE or `loomwright@…` ⇒ none
# (the last three with a `dev_bot_invalid` stderr line, at most once per run: the body and the stand-in
# share one cached check). Every failed/refused/skipped outcome but out_of_scope, and every receiver
# fallback outcome (sent included), writes one `pr-claim: park handover= handoff= reason= pr=` stderr line.
#
# SEAMS (`seams`, a read query for tests; no GitHub call, no scope check, no <pr_url>, exit 0): six fixed
# `key=value` lines from the constants the park code uses — env_cli, env_checkout, env_dev_bot and
# env_merge_bot (the four settings variable NAMES, never their values), claim_step_rel (the claim-step
# path relative to a checkout) and guard_marker (the trailing marker of the claim-guard hook command).
# Core tests read every vendor string from here, so no file outside adapters/ has to name one.
#
# PROBE (`probe-url <checkout>`, no GitHub call, no scope check): the synthetic
# `https://github.com/<owner>/<repo>/pull/1` built from the checkout's `origin` remote (https, https with
# userinfo, ssh:// or scp-style git@; a trailing `.git` or `/` dropped), the URL a caller hands `scope` to
# ask whether its repo is in the claim scope. Exit 1 with nothing printed for a missing or non-GitHub
# origin (out of the claim scope, fail-OPEN); exit 2 for a bad argument. The one copy of the origin
# rule: the driver and the lane launcher both ask this query.
#
# GUARD (`guard [--root <checkout>]`, no GitHub call, no scope check, exit 0; 2 on a bad argument): one
# line, `guard=absent` or `guard=active source=<where>[ reason=unreadable]`. Active when the session runs
# in an Orca terminal (ORCA_PANE_KEY or ORCA_AGENT_PANE set: the Orca worker's guard sees its tool calls;
# source=orca_terminal), or when a Claude Code settings file this session loads names the claim-guard
# hook marker (the `guard_marker` seam): user_settings ($LOOMWRIGHT_CLAUDE_SETTINGS, else
# ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json), user_local_settings, project_settings and
# project_local_settings (<checkout>/.claude/, default $PWD), managed_settings (the macOS and Linux
# managed-settings.json paths; $LOOMWRIGHT_CLAUDE_MANAGED_SETTINGS, colon-separated, replaces the list —
# a test seam). A file that exists but cannot be read counts as active (reason=unreadable): fail CLOSED.
# Where the Orca-terminal signal comes from: it is the pair Orca's own Claude Code agent hooks read to
# tell they run in an Orca pane. The installed hook (~/.orca/agent-hooks/claude-hook.sh) sets
# ORCA_PANE_KEY from ORCA_AGENT_PANE when unset, and the hook commands Orca writes into the user's Claude
# Code settings gate on `${ORCA_PANE_KEY-}${ORCA_AGENT_PANE-}` being non-empty. Checked against that
# installed hook, not against a contract fixture (the claim markers above are the contract-pinned part).
# The review-heal driver asks this only when no holder can be resolved (no --holder, no
# LOOMWRIGHT_CLAIM_HOLDER): with no guard there is nothing to refuse the session's own writes, so it
# generates a per-run holder instead of refusing the drain (review-heal-next-step.sh CLAIM).
#
# TEST SEAMS: LOOMWRIGHT_GH_BIN (the gh binary), LOOMWRIGHT_CLAIM_NOW (epoch seconds standing in
# for the clock; digits only), LOOMWRIGHT_CLAIM_WATCHDOG_S (the park watchdog, whole seconds).
# Self-test: test-pr-claim.sh. Portability: bash 3.2, BSD + GNU.

set -u
export LC_ALL=C

CLAIM_LABEL='loomwright:claimed'
CLAIM_LABEL_PATH='loomwright%3Aclaimed'
PARKED_LABEL_PATH='loomwright%3Aparked'
CLAIM_KIND='loomwright'
DEFAULT_OWNERS='vikashruhilgit'
LEASE_DEFAULT_MIN=60
LEASE_MIN_MIN=10
LEASE_MAX_MIN=120
ASSERT_MIN_LEFT_S=300
# the park's settings (PARK below) — `seams` prints these names, and the park reads exactly these
ENV_CLI_NAME='ORCA_CLI_COMMAND'
ENV_CHECKOUT_NAME='LOOMWRIGHT_ORCA_CHECKOUT'
ENV_DEV_BOT_NAME='LOOMWRIGHT_ORCA_DEV_BOT'
ENV_MERGE_BOT_NAME='LOOMWRIGHT_ORCA_MERGE_BOT'
CLAIM_STEP_REL='cli/lib/cli/src/claim-step.js'
GUARD_TAG='# loomwright-claim-guard'
CONTRACT_URL='https://github.com/vikashruhilgit/loomwright-orca/blob/main/docs/CLAIM.md'

GH_BIN="${LOOMWRIGHT_GH_BIN:-gh}"

USAGE='usage: pr-claim.sh {take|renew|renew-if-due|assert|release} <pr_url> [--holder <id>]
       pr-claim.sh release <pr_url> --parked [--reason <text>] [--holder <id>]
       pr-claim.sh holder [--holder <id>] [--run-id <id>]
       pr-claim.sh session-check <holder>
       pr-claim.sh scope <pr_url>
       pr-claim.sh seams
       pr-claim.sh probe-url <checkout>
       pr-claim.sh guard [--root <checkout>]'

TMPD=""
# RUN_PID (orca-lib.sh): the watched child of the park, killed with its tree if this script exits early
cleanup() {
  if [ -n "${RUN_PID:-}" ]; then kill_tree "$RUN_PID"; fi
  if [ -n "$TMPD" ]; then rm -rf "$TMPD"; fi
}
trap cleanup EXIT

warn() { printf 'pr-claim: %s\n' "$*" >&2; }

# park_note <handover> <handoff> <reason>: the one stderr line of a park that did not fully succeed.
park_note() {
  printf 'pr-claim: park handover=%s handoff=%s reason=%s pr=%s#%s\n' "$1" "$2" "$3" "${SLUG:-?}" "${PRNUM:-?}" >&2
}

# usage_fail <message>: exit 2, except under `release`, which is fail-SAFE on every path.
usage_fail() {
  warn "$1"
  if [ "${SUB:-}" = "release" ]; then
    printf 'release_failed reason=%s\n' "$1"
    exit 0
  fi
  printf '%s\n' "$USAGE" >&2
  exit 2
}

# unreadable <reason>: fail CLOSED (exit 12), except under `release` (exit 0).
unreadable() {
  if [ "${SUB:-}" = "release" ]; then
    warn "release: $1"
    printf 'release_failed reason=%s\n' "$1"
    exit 0
  fi
  printf 'unreadable reason=%s\n' "$1"
  exit 12
}

lower() { printf '%s' "$1" | tr 'A-Z' 'a-z'; }

# HOLDER_RE ^[A-Za-z0-9._:@/+-]{1,100}$ (src/claim.ts). LC_ALL=C makes the class byte-wise.
valid_holder() {
  [ "${#1}" -ge 1 ] && [ "${#1}" -le 100 ] || return 1
  case "$1" in *[!A-Za-z0-9._:@/+-]*) return 1 ;; esac
  return 0
}

# Every character outside the holder alphabet becomes `-`.
sanitize_id() { printf '%s' "$1" | tr -c 'A-Za-z0-9._:@/+-' '-'; }

# The shared helpers (resolve_checkout, run_watched, kill_tree, descendants, one_line, first_line) live in
# orca-lib.sh beside this file. Located without dirname: the self-test runs this script on a PATH of a
# few named tools. A missing lib fails like an unreadable store (release: release_failed, exit 0).
case "${BASH_SOURCE[0]}" in */*) ORCA_LIB="${BASH_SOURCE[0]%/*}/orca-lib.sh" ;; *) ORCA_LIB=./orca-lib.sh ;; esac
. "$ORCA_LIB" || { SUB="${1:-}"; unreadable "cannot load $ORCA_LIB"; }

# ---------------------------------------------------------------- arguments
SUB="${1:-}"
[ "$#" -gt 0 ] && shift

PR_URL=""; HOLDER_FLAG=""; HOLDER_FLAG_SET=0; RUN_ID=""; POSITIONAL=""
PARKED=0; REASON=""; REASON_SET=0
parse_flags() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --holder)
        [ "$#" -ge 2 ] || usage_fail "--holder needs a value"
        HOLDER_FLAG="$2"; HOLDER_FLAG_SET=1; shift 2 ;;
      --run-id)
        [ "$SUB" = "holder" ] || usage_fail "--run-id is only for the holder subcommand"
        [ "$#" -ge 2 ] || usage_fail "--run-id needs a value"
        RUN_ID="$2"; shift 2 ;;
      --parked)
        [ "$SUB" = "release" ] || usage_fail "--parked is only for the release subcommand"
        PARKED=1; shift ;;
      --reason)
        [ "$SUB" = "release" ] || usage_fail "--reason is only for release --parked"
        [ "$#" -ge 2 ] || usage_fail "--reason needs a value"
        REASON="$2"; REASON_SET=1; shift 2 ;;
      --*) usage_fail "unknown option: $1" ;;
      *)
        [ -z "$POSITIONAL" ] || usage_fail "unexpected argument: $1"
        POSITIONAL="$1"; shift ;;
    esac
  done
}

# ---------------------------------------------------------------- holder
HOLDER=""
# resolve_holder <may_generate 0|1>: sets HOLDER or exits 2 (release: 0).
resolve_holder() {
  local v src
  if [ "$HOLDER_FLAG_SET" = 1 ]; then
    v="$HOLDER_FLAG"; src="--holder"
  elif [ -n "${LOOMWRIGHT_CLAIM_HOLDER:-}" ]; then
    v="$LOOMWRIGHT_CLAIM_HOLDER"; src="LOOMWRIGHT_CLAIM_HOLDER"
  else
    [ "$1" = 1 ] || usage_fail "no holder: pass --holder or set LOOMWRIGHT_CLAIM_HOLDER in the session env"
    [ -n "$RUN_ID" ] || usage_fail "no holder: pass --holder, set LOOMWRIGHT_CLAIM_HOLDER, or give --run-id to generate one"
    local host rid id
    host="$(hostname -s 2>/dev/null)" || host=""
    host="${host%.local}"
    host="$(sanitize_id "$host")"
    host="${host:0:40}"
    [ -n "$host" ] || usage_fail "no holder: hostname -s printed nothing to build loomwright@<host>/<run-id> from"
    rid="$(sanitize_id "$RUN_ID")"
    id="loomwright@${host}/${rid}"
    id="${id:0:100}"
    valid_holder "$id" || usage_fail "generated holder fails HOLDER_RE: $id"
    HOLDER="$id"
    return 0
  fi
  case "$v" in
    loomwright@*) ;;
    *) usage_fail "$src must start with loomwright@ (got: $v)" ;;
  esac
  valid_holder "$v" || usage_fail "$src fails ^[A-Za-z0-9._:@/+-]{1,100}\$ (refused, never rewritten): $v"
  HOLDER="$v"
}

# ---------------------------------------------------------------- session-check (no GitHub call)
if [ "$SUB" = "session-check" ]; then
  [ "$#" -eq 1 ] || usage_fail "session-check takes exactly one <holder>"
  if [ -n "${LOOMWRIGHT_CLAIM_HOLDER:-}" ] && [ "$LOOMWRIGHT_CLAIM_HOLDER" = "$1" ]; then
    exit 0
  fi
  printf 'session_mismatch session=%s holder=%s\n' "${LOOMWRIGHT_CLAIM_HOLDER:-unset}" "$1"
  exit 13
fi

case "$SUB" in
  holder)
    parse_flags "$@"
    [ -z "$POSITIONAL" ] || usage_fail "holder takes no positional argument"
    resolve_holder 1
    printf '%s\n' "$HOLDER"
    exit 0 ;;
  seams)
    [ "$#" -eq 0 ] || usage_fail "seams takes no argument"
    printf 'env_cli=%s\nenv_checkout=%s\nenv_dev_bot=%s\nenv_merge_bot=%s\nclaim_step_rel=%s\nguard_marker=%s\n' \
      "$ENV_CLI_NAME" "$ENV_CHECKOUT_NAME" "$ENV_DEV_BOT_NAME" "$ENV_MERGE_BOT_NAME" "$CLAIM_STEP_REL" "${GUARD_TAG#\# }"
    exit 0 ;;
  guard)
    # GUARD in the header: is a claim-guard watching this session's tool calls? No GitHub call.
    g_root="$PWD"
    if [ "$#" -gt 0 ]; then
      [ "$1" = --root ] && [ "$#" -eq 2 ] && [ -n "$2" ] || usage_fail "guard takes only [--root <checkout>]"
      g_root="$2"
    fi
    # Orca-pane signal: source cited in the GUARD header paragraph (Orca's own agent hook reads this pair).
    if [ -n "${ORCA_PANE_KEY:-}${ORCA_AGENT_PANE:-}" ]; then
      printf 'guard=active source=orca_terminal\n'; exit 0
    fi
    g_cfg="${CLAUDE_CONFIG_DIR:-${HOME:-}/.claude}"
    g_managed="${LOOMWRIGHT_CLAUDE_MANAGED_SETTINGS-/Library/Application Support/ClaudeCode/managed-settings.json:/etc/claude-code/managed-settings.json}"
    g_list="user_settings=${LOOMWRIGHT_CLAUDE_SETTINGS:-$g_cfg/settings.json}
user_local_settings=$g_cfg/settings.local.json
project_settings=$g_root/.claude/settings.json
project_local_settings=$g_root/.claude/settings.local.json"
    g_old_ifs="$IFS"; IFS=':'
    for g_m in $g_managed; do [ -z "$g_m" ] || g_list="$g_list
managed_settings=$g_m"; done
    IFS="$g_old_ifs"
    while IFS= read -r g_line; do
      g_src="${g_line%%=*}"; g_f="${g_line#*=}"
      [ -e "$g_f" ] || continue
      if [ ! -r "$g_f" ] || [ -d "$g_f" ]; then
        printf 'guard=active source=%s reason=unreadable\n' "$g_src"; exit 0
      fi
      grep -qF "${GUARD_TAG#\# }" "$g_f" 2>/dev/null; g_rc=$?
      case "$g_rc" in
        0) printf 'guard=active source=%s\n' "$g_src"; exit 0 ;;
        1) ;;
        *) printf 'guard=active source=%s reason=unreadable\n' "$g_src"; exit 0 ;;
      esac
    done <<EOF
$g_list
EOF
    printf 'guard=absent\n'
    exit 0 ;;
  probe-url)
    [ "$#" -eq 1 ] && [ -n "$1" ] || usage_fail "probe-url takes exactly one <checkout>"
    pu="$(git -C "$1" remote get-url origin 2>/dev/null)" || exit 1
    pu_re='^(https://([^@/]+@)?|ssh://git@|git@)github\.com[:/]([A-Za-z0-9-]+)/([A-Za-z0-9_.-]+)/?$'
    [[ "$pu" =~ $pu_re ]] || exit 1
    pu_o="${BASH_REMATCH[3]}"; pu_r="${BASH_REMATCH[4]%.git}"
    case "$pu_r" in ''|.|..) exit 1 ;; esac
    printf 'https://github.com/%s/%s/pull/1\n' "$pu_o" "$pu_r"
    exit 0 ;;
  take|renew|renew-if-due|assert|release) parse_flags "$@" ;;
  scope)
    parse_flags "$@"
    [ "$HOLDER_FLAG_SET" = 0 ] || usage_fail "scope takes only <pr_url> (it resolves no holder)" ;;
  '') usage_fail "missing subcommand" ;;
  *) usage_fail "unknown subcommand: $SUB" ;;
esac

[ "$REASON_SET" = 0 ] || [ "$PARKED" = 1 ] || usage_fail "--reason is only for release --parked"
PR_URL="$POSITIONAL"
[ -n "$PR_URL" ] || usage_fail "$SUB needs a <pr_url>"
url_re='^https://github\.com/([A-Za-z0-9-]+)/([A-Za-z0-9_.-]+)/pull/([1-9][0-9]*)([/?#].*)?$'
[[ "$PR_URL" =~ $url_re ]] || usage_fail "not a GitHub PR URL: $PR_URL"
OWNER="${BASH_REMATCH[1]}"; REPO="${BASH_REMATCH[2]}"; PRNUM="${BASH_REMATCH[3]}"
case "$REPO" in .|..) usage_fail "not a GitHub PR URL: $PR_URL" ;; esac
SLUG="$OWNER/$REPO"

# ---------------------------------------------------------------- scope (before ANY GitHub call)
in_scope() {
  local list o want any=0
  want="$(lower "$OWNER")"
  list="$(printf '%s' "${LOOMWRIGHT_CLAIM_OWNERS:-}" | tr ',' ' ')"
  set -f
  for o in $list; do
    any=1
    if [ "$(lower "$o")" = "$want" ]; then set +f; return 0; fi
  done
  set +f
  [ "$any" = 1 ] && return 1
  [ "$want" = "$DEFAULT_OWNERS" ]
}
if ! in_scope; then printf 'skipped reason=out_of_scope\n'; exit 0; fi
if ! command -v "$GH_BIN" >/dev/null 2>&1; then
  [ "$PARKED" = 0 ] || park_note skipped skipped gh_unavailable
  printf 'skipped reason=gh_unavailable\n'; exit 0
fi
# `scope` is exactly the check above: no holder, lease, clock or GitHub call after it.
if [ "$SUB" = scope ]; then printf 'in_scope\n'; exit 0; fi

resolve_holder 0

LEASE_MIN="$LEASE_DEFAULT_MIN"
if [ "$SUB" = take ] || [ "$SUB" = renew ] || [ "$SUB" = renew-if-due ]; then
  if [ -n "${LOOMWRIGHT_CLAIM_LEASE_MIN:-}" ]; then
    case "$LOOMWRIGHT_CLAIM_LEASE_MIN" in
      [1-9]|[1-9][0-9]|[1-9][0-9][0-9]) LEASE_MIN="$LOOMWRIGHT_CLAIM_LEASE_MIN" ;;
      *) usage_fail "LOOMWRIGHT_CLAIM_LEASE_MIN must be a whole number of minutes, $LEASE_MIN_MIN-$LEASE_MAX_MIN (got: $LOOMWRIGHT_CLAIM_LEASE_MIN)" ;;
    esac
    if [ "$LEASE_MIN" -lt "$LEASE_MIN_MIN" ] || [ "$LEASE_MIN" -gt "$LEASE_MAX_MIN" ]; then
      usage_fail "LOOMWRIGHT_CLAIM_LEASE_MIN must be $LEASE_MIN_MIN-$LEASE_MAX_MIN (got: $LEASE_MIN)"
    fi
  fi
fi

# No jq: fail CLOSED (release: release_failed), except `release --parked`, whose fallback still adds
# the label (no jq needed) and reports claim_step_unavailable (B5/B6).
JQ_OK=1
if ! command -v jq >/dev/null 2>&1; then
  [ "$PARKED" = 1 ] || unreadable "jq is not installed"
  JQ_OK=0
fi
TMPD="$(mktemp -d "${TMPDIR:-/tmp}/pr-claim.XXXXXX")" || TMPD=""
[ -n "$TMPD" ] || unreadable "cannot create a temp dir"

case "${LOOMWRIGHT_CLAIM_NOW:-}" in
  '') if [ "$JQ_OK" = 1 ]; then NOW="$(jq -n 'now | floor')" || NOW=""; else NOW=0; fi ;;
  *[!0-9]*) usage_fail "LOOMWRIGHT_CLAIM_NOW must be epoch seconds" ;;
  *) NOW="$LOOMWRIGHT_CLAIM_NOW" ;;
esac
case "$NOW" in ''|*[!0-9]*) unreadable "cannot read the clock" ;; esac

iso_of() { jq -nr --argjson t "$1" '$t | todate'; }

# ---------------------------------------------------------------- GitHub calls
GH_ERR=""
# NETWORK RETRY (automate-followups/41; run automate-2026-12-17-202218 lane L6: one `error connecting to
# api.github.com` on a renew-if-due read ended a healthy drain for good). A call whose failure is TRANSIENT —
# net-transient.sh's one answer: a connection error or an HTTP 5xx, never a 4xx or a refusal — is tried again after
# each delay in LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS (seconds, default `5 15 30 60`, about two minutes; an empty value
# is no retry). Only a read or an idempotent write is retried: GET, PATCH (the renew edits our one marker in place)
# and DELETE. A POST (the take's comment create, the label add) is tried ONCE — a POST whose answer was lost may have
# landed, and a retry could post a second marker. The exit codes do not change: a held / expired / not_held answer
# is never an error here, and a call still failing after the delays is the same exit 12 as before.
NET_LIB="${BASH_SOURCE[0]%/*}/../../net-transient.sh"
case "${BASH_SOURCE[0]}" in */*) ;; *) NET_LIB=../../net-transient.sh ;; esac
# shellcheck source=../../net-transient.sh disable=SC1091
# no library ⇒ nothing is transient and every call reads as a POST: one try, as before
. "$NET_LIB" 2>/dev/null || { net_transient() { return 1; }; net_gh_method() { printf POST; }; }
NET_DELAYS="${LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS-5 15 30 60}"
case "$NET_DELAYS" in *[!0-9\ ]*) NET_DELAYS="5 15 30 60" ;; esac
# gh_api <args…>: runs `gh api <args…>`; stdout in $TMPD/out, first stderr line in GH_ERR.
gh_api() {
  local rc d m
  m="$(net_gh_method "$@")"   # what gh will send: a field or body with no -X is a POST, never retried
  "$GH_BIN" api "$@" </dev/null >"$TMPD/out" 2>"$TMPD/err"
  rc=$?
  if [ "$rc" != 0 ] && [ "$m" != POST ]; then
    for d in $NET_DELAYS; do
      net_transient "$(tr -d '\r' <"$TMPD/err")" || break
      warn "gh api $m failed with a transient error — retrying in ${d}s: $(tr -d '\r' <"$TMPD/err" | sed -n '/[^[:space:]]/{p;q;}')"
      sleep "$d"
      "$GH_BIN" api "$@" </dev/null >"$TMPD/out" 2>"$TMPD/err"
      rc=$?
      [ "$rc" = 0 ] && break
    done
  fi
  GH_ERR="$(tr -d '\r' <"$TMPD/err" | sed -n '/[^[:space:]]/{p;q;}')"
  [ -n "$GH_ERR" ] || GH_ERR="gh api exited $rc"
  return "$rc"
}
err_is_404() { grep -qiE 'HTTP 404|Label does not exist|Not Found' "$TMPD/err" 2>/dev/null; }

# The counting-marker reader (CLAIM.md "Marker format", "Who can claim", "Liveness", "The holder").
# Input: the slurped `gh api --paginate` pages. Output: every COUNTING marker, sorted by created_at
# then comment id, each {id, holder, kind, lease_until, lease_epoch, live}. A marker counts only
# when its author is OWNER/MEMBER/COLLABORATOR, the FIRST MARKER_RE match in the body has a valid
# holder, a v1 kind and a strict lease. lease_until counts only in the one form CLAIM.md writes,
# YYYY-MM-DDTHH:MM:SSZ, AND only when it is a real UTC time: its epoch, formatted back with todate,
# gives the same string (lease_epoch_strict; loomwright-orca#14). So 2026-02-30, 2027-02-29,
# 24:00:00 and :60 never count, nor do a fraction (.000Z, .5Z), any offset, a lowercase z, a date
# alone, no seconds, a leading space or RFC 1123. No fraction is truncated. The vectors are pinned in
# fixtures/lease-until-vectors.json. GitHub's created_at only orders markers, so it keeps the
# lenient parse (ts_epoch, which also takes a fraction).
CLAIMS_JQ='
def ts_epoch:
  if type == "string"
     and test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]+)?Z\\z")
  then (sub("\\.[0-9]+Z\\z"; "Z") | try fromdateiso8601 catch null)
  else null end;
def lease_epoch_strict:
  if type == "string"
     and test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\\z")
  then (. as $s | (try fromdateiso8601 catch null)
        | if . == null then null elif (todate == $s) then . else null end)
  else null end;
if all(.[]; type == "array") then (add // []) else error("a comments page is not an array") end
| [ .[]
    | if type == "object" and (.id | type) == "number" then . else error("a comment has no numeric id") end
    | . as $c
    | ($c.created_at | ts_epoch) as $ce
    | if $ce == null then error("comment \($c.id) has an unparseable created_at") else . end
    | ($c.author_association // "") as $a
    | select($a == "OWNER" or $a == "MEMBER" or $a == "COLLABORATOR")
    | (if ($c.body | type) == "string" then $c.body else "" end)
    | [match("<!-- loomwright-claim v1 holder=(\\S+) kind=(\\S+) lease_until=(\\S+) -->")]
    | select(length > 0)
    | (.[0].captures | map(.string)) as [$h, $k, $l]
    | select($h | test("\\A[A-Za-z0-9._:@/+-]{1,100}\\z"))
    | select($k == "orca-bot" or $k == "loomwright")
    | ($l | lease_epoch_strict) as $le
    | select($le != null)
    | {id: $c.id, holder: $h, kind: $k, lease_until: $l, lease_epoch: $le,
       created_epoch: $ce, live: ($le > $now)}
  ]
| sort_by(.created_epoch, .id)
'

CLAIMS="[]"
# read_claims: sets CLAIMS, or returns 1 with the reason in GH_ERR.
read_claims() {
  gh_api --paginate "repos/$SLUG/issues/$PRNUM/comments?per_page=100" || return 1
  if ! CLAIMS="$(jq -cs --argjson now "$NOW" "$CLAIMS_JQ" <"$TMPD/out" 2>"$TMPD/jqerr")"; then
    GH_ERR="unparseable comments JSON: $(sed -n '1p' "$TMPD/jqerr")"
    return 1
  fi
  return 0
}

# The holder: the earliest-created LIVE counting marker. Sets W_ID W_HOLDER W_KIND W_LEASE W_EPOCH
# (all empty when the PR is free).
winner() {
  local line
  line="$(printf '%s' "$CLAIMS" | jq -r 'map(select(.live)) | .[0]
    | if . == null then "" else [.id, .holder, .kind, .lease_until, .lease_epoch] | @tsv end')"
  W_ID=""; W_HOLDER=""; W_KIND=""; W_LEASE=""; W_EPOCH=""
  [ -n "$line" ] || return 0
  IFS="$(printf '\t')" read -r W_ID W_HOLDER W_KIND W_LEASE W_EPOCH <<EOF
$line
EOF
}

# claim_ids <jq select expr>: comment ids of counting markers matching it, one per line.
claim_ids() {
  printf '%s' "$CLAIMS" | jq -r --arg me "$HOLDER" ".[] | select($1) | .id"
}

claim_body() {
  printf '<!-- loomwright-claim v1 holder=%s kind=%s lease_until=%s -->\n' "$1" "$CLAIM_KIND" "$2"
  printf '\360\237\224\222 Claimed by `%s` (%s) until %s. ' "$1" "$CLAIM_KIND" "$2"
  printf 'Other automation should leave this PR alone until the claim is released or the lease expires. '
  printf 'Contract: %s' "$CONTRACT_URL"
}

delete_comment() { gh_api -X DELETE "repos/$SLUG/issues/comments/$1" >/dev/null; }

# remove_label <url-encoded name>: 0 removed, 3 was not on the PR (404), 1 failed.
remove_label() {
  if gh_api -X DELETE "repos/$SLUG/issues/$PRNUM/labels/$1"; then return 0; fi
  if err_is_404; then return 3; fi
  return 1
}

PARKED_NOTE=""
# A successful take (taken or renewed) removes `loomwright:parked`; a failure never undoes it.
drop_parked_label() {
  remove_label "$PARKED_LABEL_PATH"
  if [ "$?" -eq 1 ]; then
    warn "parked_label=remove_failed pr=$SLUG#$PRNUM: $GH_ERR"
    PARKED_NOTE=" parked_label=remove_failed"
  fi
}

print_held() { # [extra]
  printf 'held holder=%s kind=%s lease_until=%s%s\n' "$W_HOLDER" "$W_KIND" "$W_LEASE" "${1:-}"
}

# No live claim of ours: `expired` when a marker of ours exists (all expired), else `not_held`.
print_not_live() {
  if [ -n "$(claim_ids '.holder == $me')" ]; then
    printf 'expired holder=%s\n' "$HOLDER"
  else
    printf 'not_held holder=%s\n' "$HOLDER"
  fi
}

# renew_apply: we are the live holder (winner() ran). Edit our marker in place with a fresh lease,
# then delete duplicate markers of ours (best effort). Sets NEW_LEASE. Fails CLOSED on the edit.
NEW_LEASE=""
renew_apply() {
  local id
  NEW_LEASE="$(iso_of $((NOW + LEASE_MIN * 60)))" || unreadable "cannot format the lease"
  gh_api -X PATCH "repos/$SLUG/issues/comments/$W_ID" -f "body=$(claim_body "$HOLDER" "$NEW_LEASE")" \
    >/dev/null || unreadable "$GH_ERR"
  for id in $(claim_ids ".holder == \$me and .id != $W_ID"); do
    delete_comment "$id" || warn "could not delete duplicate marker comment $id: $GH_ERR"
  done
}

# ---------------------------------------------------------------- subcommands
cmd_take() {
  local id mine
  read_claims || unreadable "$GH_ERR"
  winner
  if [ -n "$W_ID" ] && [ "$W_HOLDER" != "$HOLDER" ]; then print_held; exit 10; fi
  if [ -n "$W_ID" ]; then
    # Taking what we already hold is a renew: one marker, edited in place.
    renew_apply
    drop_parked_label
    printf 'renewed holder=%s lease_until=%s comment=%s%s\n' "$HOLDER" "$NEW_LEASE" "$W_ID" "$PARKED_NOTE"
    exit 0
  fi
  # Free. Expired markers no longer count; delete them (best effort).
  for id in $(claim_ids '.live | not'); do delete_comment "$id" || true; done
  NEW_LEASE="$(iso_of $((NOW + LEASE_MIN * 60)))" || unreadable "cannot format the lease"
  gh_api -X POST "repos/$SLUG/issues/$PRNUM/comments" -f "body=$(claim_body "$HOLDER" "$NEW_LEASE")" \
    || unreadable "$GH_ERR"
  mine="$(jq -r '.id | numbers' <"$TMPD/out" 2>/dev/null)"
  case "$mine" in ''|*[!0-9]*) unreadable "the created claim comment has no numeric id" ;; esac
  # Race check (CLAIM.md take step 4): re-read; the earliest-created live marker wins.
  if ! read_claims; then
    local why="$GH_ERR"
    delete_comment "$mine" || warn "could not delete our claim comment $mine: $GH_ERR"
    unreadable "$why"
  fi
  winner
  if [ "$W_ID" != "$mine" ]; then
    delete_comment "$mine" || warn "could not delete our losing claim comment $mine: $GH_ERR"
    if [ -n "$W_ID" ]; then print_held " reason=lost-race"; exit 10; fi
    unreadable "claim comment $mine on $SLUG#$PRNUM did not read back as a counting marker (is the gh account an owner, member or collaborator of the repo?)"
  fi
  local label_note=""
  if ! gh_api -X POST "repos/$SLUG/issues/$PRNUM/labels" -f "labels[]=$CLAIM_LABEL" >/dev/null; then
    warn "claimed_label=add_failed pr=$SLUG#$PRNUM: $GH_ERR"
    label_note=" claimed_label=add_failed"
  fi
  drop_parked_label
  printf 'taken holder=%s lease_until=%s comment=%s%s%s\n' "$HOLDER" "$NEW_LEASE" "$mine" "$label_note" "$PARKED_NOTE"
  exit 0
}

cmd_renew() { # <if_due 0|1>
  read_claims || unreadable "$GH_ERR"
  winner
  if [ -n "$W_ID" ] && [ "$W_HOLDER" != "$HOLDER" ]; then print_held; exit 10; fi
  # An expired claim is never revived: take again, so a late renew cannot beat a fresh taker.
  if [ -z "$W_ID" ]; then print_not_live; exit 11; fi
  if [ "$1" = 1 ] && [ $(( (W_EPOCH - NOW) * 2 )) -ge $((LEASE_MIN * 60)) ]; then
    printf 'not_due holder=%s lease_until=%s remaining_s=%s\n' "$HOLDER" "$W_LEASE" $((W_EPOCH - NOW))
    exit 0
  fi
  renew_apply
  printf 'renewed holder=%s lease_until=%s comment=%s\n' "$HOLDER" "$NEW_LEASE" "$W_ID"
  exit 0
}

cmd_assert() {
  read_claims || unreadable "$GH_ERR"
  winner
  if [ -n "$W_ID" ] && [ "$W_HOLDER" != "$HOLDER" ]; then print_held; exit 10; fi
  if [ -z "$W_ID" ]; then print_not_live; exit 11; fi
  if [ $((W_EPOCH - NOW)) -lt "$ASSERT_MIN_LEFT_S" ]; then
    printf 'expiring holder=%s lease_until=%s remaining_s=%s\n' "$HOLDER" "$W_LEASE" $((W_EPOCH - NOW))
    exit 11
  fi
  printf 'asserted holder=%s lease_until=%s remaining_s=%s\n' "$HOLDER" "$W_LEASE" $((W_EPOCH - NOW))
  exit 0
}

# release_plain: delete every marker of ours; remove `loomwright:claimed` only when no counting
# live marker remains (a marker of ours whose delete failed still counts). Never exits non-zero.
# Sets REL_REMOVED REL_FAILED REL_LABEL (removed|absent|kept|remove_failed).
REL_REMOVED=0; REL_FAILED=0; REL_LABEL=kept
release_plain() {
  local id live_left=0
  for id in $(claim_ids '.holder == $me'); do
    if delete_comment "$id"; then
      REL_REMOVED=$((REL_REMOVED + 1))
    else
      REL_FAILED=$((REL_FAILED + 1))
      warn "release: could not delete our claim comment $id: $GH_ERR"
      [ -n "$(claim_ids ".id == $id and .live")" ] && live_left=1
    fi
  done
  [ -n "$(claim_ids '.holder != $me and .live')" ] && live_left=1
  REL_LABEL=kept
  if [ "$live_left" = 0 ]; then
    remove_label "$CLAIM_LABEL_PATH"
    case "$?" in
      0) REL_LABEL=removed ;;
      3) REL_LABEL=absent ;;
      *) REL_LABEL=remove_failed; warn "release: could not remove $CLAIM_LABEL: $GH_ERR" ;;
    esac
  fi
}

cmd_release() {
  read_claims || unreadable "$GH_ERR"
  release_plain
  local note=""
  [ "$REL_FAILED" -eq 0 ] || note=" delete_failed=$REL_FAILED"
  printf 'released removed=%s label=%s%s\n' "$REL_REMOVED" "$REL_LABEL" "$note"
  exit 0
}

# ---------------------------------------------------------------- release --parked (HANDOFF.md §5)
# each setting read through its name constant (indirect expansion), so `seams` cannot drift from the park
MERGE_BOT="${!ENV_MERGE_BOT_NAME:-pr-merge}"
ORCA_CMD="${!ENV_CLI_NAME:-orca}"
HANDOFF_HEADER='loomwright-handoff v1'
PARKED_LABEL='loomwright:parked'
WATCHDOG_S=20
case "${LOOMWRIGHT_CLAIM_WATCHDOG_S:-}" in
  [1-9]|[1-9][0-9]|[1-9][0-9][0-9]) WATCHDOG_S="$LOOMWRIGHT_CLAIM_WATCHDOG_S" ;;
esac

# claim_step <tag> <holder for the child env> <args…>: one watched claim-step.js call (orca-lib.sh's
# run_watched: stdout / stderr in $TMPD/<tag>.out / .err, RUN_RC, RUN_TIMED_OUT).
claim_step() {
  local tag="$1" as="$2"
  shift 2
  run_watched "$WATCHDOG_S" "$TMPD" /dev/null "$tag" env LOOMWRIGHT_CLAIM_HOLDER="$as" "$NODE_BIN" "$CLAIM_STEP" "$@"
}

# claim_step_ok <tag>: 0 only for exit 0 and exactly one JSON object whose top-level ok is the
# boolean true. `{"ok":"true"}`, `{}`, text, no output, a non-zero exit or a timeout are refusals.
claim_step_ok() {
  [ "$RUN_TIMED_OUT" = 0 ] && [ "$RUN_RC" = 0 ] || return 1
  jq -se 'length == 1 and (.[0] | type == "object") and .[0].ok == true' <"$TMPD/$1.out" >/dev/null 2>&1
}

# claim_step_why <tag>: why a claim-step.js call did not succeed, one line.
claim_step_why() {
  local w=""
  if [ "$RUN_TIMED_OUT" = 1 ]; then printf 'timeout'; return 0; fi
  if jq -se 'length == 1 and (.[0] | type == "object")' <"$TMPD/$1.out" >/dev/null 2>&1; then
    w="$(jq -sr '.[0] | (.reason // .error // empty) | strings' <"$TMPD/$1.out" 2>/dev/null)"
    [ -n "$w" ] || w="no ok:true answer (exit $RUN_RC)"
  elif [ -s "$TMPD/$1.out" ]; then
    w="$(first_line "$TMPD/$1.err")"
    [ -n "$w" ] || w="unparseable answer (exit $RUN_RC)"
  else
    w="$(first_line "$TMPD/$1.err")"
    [ -n "$w" ] || w="no answer (exit $RUN_RC)"
  fi
  one_line "$w"
}

PARKED_STATUS=failed
add_parked_label() {
  if gh_api -X POST "repos/$SLUG/issues/$PRNUM/labels" -f "labels[]=$PARKED_LABEL" >/dev/null; then
    PARKED_STATUS=added
  else
    PARKED_STATUS=failed
    warn "parked_label=add_failed pr=$SLUG#$PRNUM: $GH_ERR"
  fi
}

# release_for_park: the plain release, never exiting. Sets REL_NOTE (empty unless something failed).
REL_NOTE=""
release_for_park() {
  REL_NOTE=""
  if [ "$JQ_OK" = 0 ]; then
    warn "release: jq is not installed"
    REL_NOTE=" release_failed=jq is not installed"
  elif read_claims; then
    release_plain
    [ "$REL_FAILED" -eq 0 ] || REL_NOTE=" delete_failed=$REL_FAILED"
  else
    warn "release: $GH_ERR"
    REL_NOTE=" release_failed=$(one_line "$GH_ERR")"
  fi
}

# park_fallback <refused|skipped> <reason>: release first, THEN the label, no handoff. Exits 0.
park_fallback() {
  release_for_park
  add_parked_label
  printf 'released parked=%s handover=%s handoff=skipped reason=%s checkout=%s%s\n' \
    "$PARKED_STATUS" "$1" "$2" "$CHECKOUT_SRC" "$REL_NOTE"
  park_note "$1" skipped "$2"
  exit 0
}

# dev_ok_bot: the ONE dev-bot validity rule (the body's dev-bot: line and the receiver fallback's stand-in
# both read it). Sets DEV_OK_BOT to the dev bot when it is non-empty, not `none` (any case), passes
# HOLDER_RE and is not `loomwright@…`; else empty, with one `dev_bot_invalid` stderr line for a set but
# invalid value. The verdict is cached on the first call, so the warning is written at most once per run.
DEV_OK_CACHED=0; DEV_OK_BOT=""
dev_ok_bot() {
  local dev="${!ENV_DEV_BOT_NAME:-}" ok=1
  [ "$DEV_OK_CACHED" = 0 ] || return 0
  DEV_OK_CACHED=1
  DEV_OK_BOT=""
  [ -n "$dev" ] || return 0
  case "$dev" in loomwright@*) ok=0 ;; esac
  if [ "$(lower "$dev")" = none ] || ! valid_holder "$dev"; then ok=0; fi
  if [ "$ok" = 0 ]; then warn "dev_bot_invalid value=$dev"; return 0; fi
  DEV_OK_BOT="$dev"
}

# handoff_body: the loomwright-handoff v1 body (docs/HANDOFF.md §1; parseHandoff reads it).
handoff_body() {
  local dev why
  dev_ok_bot
  dev="${DEV_OK_BOT:-none}"
  why="$(one_line "$REASON")"
  [ -n "$why" ] || why=unspecified
  printf '%s\n' "$HANDOFF_HEADER" "repo: $SLUG" "pr: $PRNUM" "project: $REPO" "dev-bot: $dev" \
    "head: $HEAD_SHA" "round: 1" "reason: $why" "holder: $HOLDER"
}

# rcv_why <exit code>: the receiver answer's reason (loomwright-orca docs/HANDOFF.md §"Receiver readiness"),
# the ONE mapping the receiver call and a `not-accepting` handover refusal share. Sets RCV_WHY; empty
# means accepting (exit 0 only).
RCV_WHY=""
rcv_why() {
  case "$1" in
    0) RCV_WHY="" ;;
    11) RCV_WHY=not_accepting ;;
    20) RCV_WHY=receiver_unknown ;;
    *) RCV_WHY=receiver_unavailable ;;
  esac
}

# handover_not_accepting: 0 when the handover was refused `not-accepting` — exit 11 or 20 and ONE JSON
# object whose `reason` is "not-accepting" (no timeout). Any other refusal returns 1.
handover_not_accepting() {
  [ "$RUN_TIMED_OUT" = 0 ] || return 1
  case "$RUN_RC" in 11|20) ;; *) return 1 ;; esac
  jq -se 'length == 1 and (.[0] | type == "object") and .[0].reason == "not-accepting"' \
    <"$TMPD/handover.out" >/dev/null 2>&1
}

# resolve_stand_in: who the receiver fallback tells. Sets STAND_IN: the merge-bot setting when set and
# non-empty, else the dev bot when dev_ok_bot accepts it, else empty (none: no send).
STAND_IN=""
resolve_stand_in() {
  STAND_IN=""
  if [ -n "${!ENV_MERGE_BOT_NAME:-}" ]; then
    STAND_IN="${!ENV_MERGE_BOT_NAME}"
    return 0
  fi
  dev_ok_bot
  # DEV_OK_BOT is empty unless the dev bot passed the rule, so this leaves STAND_IN empty (none) otherwise
  STAND_IN="$DEV_OK_BOT"
  return 0
}

# receiver_fallback_done <sent|failed|skipped> [reason suffix]: the receiver fallback's one result line and
# its park stderr line. Exits 0.
RCV_HO=skipped; RCV_REASON=""
receiver_fallback_done() {
  local why="$RCV_REASON${2:-}"
  printf 'released parked=%s handover=%s handoff=%s stand_in=%s reason=%s checkout=%s%s\n' \
    "$PARKED_STATUS" "$RCV_HO" "$1" "${STAND_IN:-none}" "$why" "$CHECKOUT_SRC" "$REL_NOTE"
  park_note "$RCV_HO" "$1" "$why"
  exit 0
}

# park_receiver_fallback <skipped|refused> <reason>: the receiver is not taking work. Release first, THEN
# the label, then ONE status send of the handoff body to the stand-in (no retry, no hand-back). Exits 0.
RCV_HANDOFF=skipped
park_receiver_fallback() {
  local err
  RCV_HO="$1"; RCV_REASON="$2"
  release_for_park   # receiver fallback (a)
  add_parked_label
  resolve_stand_in
  [ -n "$STAND_IN" ] || receiver_fallback_done skipped
  run_watched "$WATCHDOG_S" "$TMPD" "$TMPD/body" send "$ORCA_CMD" orchestration send --to "bot:$STAND_IN" --type status \
    --subject "loomwright-handoff $SLUG#$PRNUM" --body-file -
  if [ "$RUN_TIMED_OUT" = 0 ] && [ "$RUN_RC" = 0 ]; then receiver_fallback_done sent; fi
  if [ "$RUN_TIMED_OUT" = 1 ]; then err=timeout
  else
    err="$(first_line "$TMPD/send.err")"
    [ -n "$err" ] || err="$(first_line "$TMPD/send.out")"
    [ -n "$err" ] || err="exit $RUN_RC"
    err="$(one_line "$err")"
  fi
  RCV_HANDOFF=failed   # send failed: no retry, no hand-back
  receiver_fallback_done "$RCV_HANDOFF" " ($err)"
}

HEAD_SHA=""; NODE_BIN=""; CLAIM_STEP=""
cmd_release_parked() {
  local p why restored backwhy
  # 1. pre-checks, before any write.
  [ "${LOOMWRIGHT_ORCA_PARK_HANDOFF:-}" != 0 ] || park_fallback skipped disabled
  resolve_checkout "$ENV_CHECKOUT_NAME" "$GUARD_TAG"
  p="$(command -v "$ORCA_CMD" 2>/dev/null)" || p=""
  [ -n "$p" ] && [ -f "$p" ] && [ -x "$p" ] || park_fallback skipped orca_unavailable
  [ "$JQ_OK" = 1 ] || park_fallback skipped claim_step_unavailable
  [ -n "$CHECKOUT" ] || park_fallback skipped claim_step_unavailable
  CLAIM_STEP="$CHECKOUT/$CLAIM_STEP_REL"
  [ -f "$CLAIM_STEP" ] || park_fallback skipped claim_step_unavailable
  NODE_BIN="$(command -v node 2>/dev/null)" || NODE_BIN=""
  [ -n "$NODE_BIN" ] && [ -f "$NODE_BIN" ] && [ -x "$NODE_BIN" ] || park_fallback skipped claim_step_unavailable
  if "$GH_BIN" pr view "$PRNUM" -R "$SLUG" --json headRefOid </dev/null >"$TMPD/head" 2>"$TMPD/err"; then
    HEAD_SHA="$(jq -r '.headRefOid | strings' <"$TMPD/head" 2>/dev/null)" || HEAD_SHA=""
  fi
  HEAD_SHA="$(lower "$HEAD_SHA")"
  [[ "$HEAD_SHA" =~ ^[0-9a-f]{40}$ ]] || park_fallback skipped head_unreadable
  handoff_body >"$TMPD/body"

  # R. ask the receiver before any GitHub write; only exit 0 accepts (the exit code decides).
  claim_step receiver "$HOLDER" receiver --to "$MERGE_BOT"
  rcv_why "$RUN_RC"
  [ "$RUN_TIMED_OUT" = 0 ] || RCV_WHY=timeout
  [ -z "$RCV_WHY" ] || park_receiver_fallback skipped "$RCV_WHY"

  # 2. hand the claim over (no gap, never two holders: claim-step.js is the one implementation).
  claim_step handover "$HOLDER" handover --repo "$SLUG" --pr "$PRNUM" --to "$MERGE_BOT" --lease-minutes 60
  if ! claim_step_ok handover; then
    if handover_not_accepting; then
      rcv_why "$RUN_RC"
      park_receiver_fallback refused "$RCV_WHY"   # AC4: handover refused not-accepting
    fi
    park_fallback refused "$(claim_step_why handover)"
  fi

  # 3. the label, then 4. the send.
  add_parked_label
  run_watched "$WATCHDOG_S" "$TMPD" "$TMPD/body" send "$ORCA_CMD" orchestration send --to "bot:$MERGE_BOT" --type status \
    --subject "loomwright-handoff $SLUG#$PRNUM" --body-file -
  if [ "$RUN_TIMED_OUT" = 0 ] && [ "$RUN_RC" = 0 ]; then
    printf 'released parked=%s handover=done handoff=sent checkout=%s\n' "$PARKED_STATUS" "$CHECKOUT_SRC"
    exit 0
  fi
  if [ "$RUN_TIMED_OUT" = 1 ]; then why=timeout
  else
    why="$(first_line "$TMPD/send.err")"
    [ -n "$why" ] || why="$(first_line "$TMPD/send.out")"
    [ -n "$why" ] || why="exit $RUN_RC"
    why="$(one_line "$why")"
  fi

  # 6. nobody was told: hand the claim back the same no-gap way, then release.
  claim_step handback "$MERGE_BOT" handover --repo "$SLUG" --pr "$PRNUM" --holder "$MERGE_BOT" --to "$HOLDER" --lease-minutes 60
  if claim_step_ok handback; then restored=true; else restored=false; backwhy="$(claim_step_why handback)"; fi
  release_for_park
  [ "$PARKED_STATUS" = added ] || add_parked_label
  printf 'released parked=%s handover=done handoff=failed reason=%s restored=%s checkout=%s%s\n' \
    "$PARKED_STATUS" "$why" "$restored" "$CHECKOUT_SRC" "$REL_NOTE"
  park_note done failed "$why"
  if [ "$restored" = false ]; then
    warn "park: restored=false: the hand-back to $HOLDER failed ($backwhy); $MERGE_BOT's marker holds $SLUG#$PRNUM until its lease ends — tell the owner"
  fi
  exit 0
}

case "$SUB" in
  take) cmd_take ;;
  renew) cmd_renew 0 ;;
  renew-if-due) cmd_renew 1 ;;
  assert) cmd_assert ;;
  release) if [ "$PARKED" = 1 ]; then cmd_release_parked; else cmd_release; fi ;;
esac
