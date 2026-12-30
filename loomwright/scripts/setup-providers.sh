#!/usr/bin/env bash
# setup-providers.sh — probe of the provider table
# (loomwright/scripts/adapters/providers/provider-<name>.sh). It reports, from
# commands it actually ran on this machine, whether each provider's CLI is
# installed, logged in, usable headless with parseable output,
# permission-pinnable and browser-capable, and ends each row with a one-line
# verdict. It routes nothing and grants nothing; the one file it writes outside
# its scratch dir is the VERDICT CACHE (below).
#
# USAGE
#   setup-providers.sh check [--no-smoke | --reuse]
#
#   --reuse      a provider whose last full check graded it `usable for write seats` less than
#                N minutes ago (the REUSE WINDOW below), whose version call prints the same
#                version string now, under the same providers dir, is NOT re-probed: its
#                recorded row is printed with an indented `reused:` line and no smoke, no auth
#                check and no permission probe run for it. Every other provider is probed as
#                without the flag. `check` with no flag always re-probes every provider.
#                `setup-routing.sh apply` runs `check --reuse`.
#
#   --no-smoke   makes NO model call: version, auth-check and help calls only (none sends a
#                prompt). The smoke, its real-HOME diagnosis rerun and the permission probe are
#                not run, so nothing is graded: a row's verdict is `not usable: installed` /
#                `not usable: auth` when the CLI is missing or its auth check SHOWED it logged out,
#                and otherwise `not graded (no model call)`. For a host's routine read, where a
#                full check would spend on every installed provider each time. `setup-routing.sh
#                apply` never uses it: a route or grant is written only from a full check's grade.
#
# This file names no vendor CLI. Every vendor string (binary name, flags,
# patterns, hints) lives in a provider-<name>.sh file as PROBE ENTRIES (below);
# adding a provider means adding one file there, never editing this one.
#
# ENV (optional)
#   LOOMWRIGHT_PROVIDERS_DIR             directory holding provider-<name>.sh
#                                        files (default: adapters/providers/
#                                        beside this script; tests point it at
#                                        a temp dir).
#   LOOMWRIGHT_PROVIDER_SMOKE_TIMEOUT    positive integer seconds bounding the
#                                        headless smoke (default 120).
#   LOOMWRIGHT_PROVIDER_QUICK_TIMEOUT    positive integer seconds bounding each
#                                        version / auth / help call (default 20).
#   LOOMWRIGHT_PROVIDER_VERDICT_REUSE_MINUTES
#                                        positive integer minutes: the REUSE
#                                        WINDOW N of `--reuse` (default 15).
#   A non-numeric, zero or empty value falls back to the default.
#   LOOMWRIGHT_PROVIDER_VERDICT_CACHE    the verdict cache file (default
#                                        ${XDG_CACHE_HOME:-$HOME/.cache}/loomwright/
#                                        provider-check-verdicts.tsv).
#   LOOMWRIGHT_JQ_BIN                    jq binary (default `jq`).
#
# COLUMNS (in this order)
#   installed    `installed <version>` | `installed: no`. An absent binary gets
#                the provider's install hint and NO other column is run.
#   auth         `auth ok` | `auth: not_logged_in` |
#                `auth: not_logged_in_isolated (ok in your shell)` |
#                `auth: unknown`, from the provider's auth-check command and its
#                ok / not-logged-in patterns (the command's output is
#                pattern-matched and never printed), run under the ISOLATED
#                HOME like every graded call (see LAUNCH below). A provider with
#                no auth-check command starts
#                `unknown` and the smoke decides: a passing smoke proves auth
#                (`auth ok (via smoke)`); a failing smoke whose output matches
#                the not-logged-in pattern gives `auth: not_logged_in (via
#                smoke)`; a smoke failing any other way leaves
#                `auth: unknown (smoke failed: <reason>)` (and
#                `auth: unknown (smoke not run)` when jq is missing).
#                `not_logged_in` prints the provider's login hint as
#                `login: <hint>`; `unknown` prints it qualified, as
#                `login (only if not logged in): <hint>`, because an unknown
#                auth state may well be a logged-in CLI.
#                When the isolated auth check (or, with no auth-check command,
#                the isolated smoke) reports no login, the same call is re-run
#                ONCE under the real HOME (`shell` home mode) as a diagnosis
#                only: logged in there => `not_logged_in_isolated` (the login
#                exists but does not cross isolation, so a routed step would
#                fail) with a `fix:` line naming the provider's declared login
#                files / env vars; not logged in there either =>
#                `not_logged_in`. The rerun never grades anything `ok`.
#   AC6 SCOPE    "logged out => the smoke is NOT run" holds only for a provider
#                that declares an auth-check command (PROBE_AUTH_ARGV). A
#                provider with none (no vendor auth-status command exists to
#                call) has the smoke as its ONLY auth signal, so a logged-out
#                CLI of that kind does get its smoke run; that smoke is what
#                reports it not_logged_in. This is a deliberate trade-off in
#                favour of real auth/headless values for such providers.
#   headless     `headless pass` | `headless: fail:timeout` |
#                `headless: fail:unparseable` | `headless: fail:exit<rc>` |
#                `headless: not run`. The smoke sends a FIXED prompt (no repo
#                content) asking for a fixed JSON reply, from a throwaway
#                `mktemp -d` cwd (never the repo), under the ISOLATED HOME
#                (the launch a routed step gets), stdin from /dev/null, bounded
#                by LOOMWRIGHT_PROVIDER_SMOKE_TIMEOUT. It is NOT run when auth
#                is not_logged_in or not_logged_in_isolated. Its stdout is
#                unwrapped with the provider's own
#                lens-contract provider_extract_text, so a pass also proves the
#                lens envelope. `fail:timeout` means the bound fired and the
#                smoke's whole process group was signalled TERM, then KILL.
#                RETRY: a smoke that fails (timeout, failed exit, unparseable)
#                is run ONCE more, from its own fresh cwd, and the column is
#                the second call's result — except when its output matches the
#                not-logged-in pattern: that is an auth signal, never retried.
#                A retry is one more model call (and a retried timeout one more
#                bound); it is shown as an indented `retry:` line (VERDICT).
#   permissions  `permissions pinnable` | `permissions: unpinnable` |
#                `permissions: unpinnable (pin flags not enforced)` |
#                `permissions: pin flags advertised (unverified)` |
#                `permissions: unknown`. A provider declaring `none` (its only
#                non-interactive mode auto-approves every tool) is unpinnable;
#                one declaring nothing is unknown; otherwise its `--help`-style
#                output must contain every declared token as a WHOLE token
#                (`--allow` is not satisfied by `--allow-all`) or it is
#                unpinnable. Tokens advertised is NECESSARY, never sufficient:
#                it reads `pin flags advertised (unverified)` until the
#                PERMISSION PROBE observes a denial. The probe runs only when
#                the tokens are all advertised, the isolated smoke passed and
#                the provider defines probe_perm_argv: one model call, isolated,
#                from a fresh empty throwaway cwd, with a FIXED prompt asking
#                the CLI to create probe.txt there. Anything appearing in that
#                cwd, or the cwd removed, replaced or made unlistable =>
#                `unpinnable (pin flags not enforced)`, final: that call is
#                never retried; the CLI answering (exit 0, its envelope
#                unwrapped) with the cwd still empty => `pinnable`; a timeout,
#                a failed exit or an unparseable answer with the cwd still
#                empty is retried ONCE (one more model call, from a fresh empty
#                cwd, shown as a `retry:` line) and the second call grades the
#                column the same way; failing again => stays
#                `pin flags advertised (unverified)`.
#   browser      `browser yes` | `browser: no` | `browser: unknown`, as declared
#                (`unknown` until a probe has shown it).
#   A ':' after a column name marks a column that did not pass.
#
# VERDICT (exactly one per row, after `=>`)
#   `not usable: <first failing column>`, columns checked installed -> auth ->
#   headless; otherwise `usable for write seats` when permissions are pinnable,
#   else `usable for read-only seats`.
#
# NOTE LINES (indented, after every other indented line of the row, the main
# loop's `blocked here:` included, so a row parser reading column-0 lines
# ignores them and `hint_of`-style readers still see the hint first):
#   `    retry: <column> — call 1 <state>, call 2 <state>`   one per retried
#        column (headless / permissions; states as in COLUMNS, a permission
#        call's as `pinnable` / `exit<rc>` / `timeout` / `unparseable` /
#        `wrote to its cwd`).
#   `    downgraded: <column> — <raw reason>`   exactly one under every row whose
#        verdict is below `usable for write seats` (each `not usable: <column>`
#        and each `usable for read-only seats`); none under a write-seat row or
#        a `not graded` row. <column> is the first failing column for `not
#        usable`, `permissions` for read-only; the raw reason is built from the
#        column state and exit/timeout facts only (`fail:exit1`, `exit3`,
#        `timeout`, `unparseable`, `unpinnable`, …), never from a CLI's output.
#   `    reused: <name>: verdict recorded <UTC time>, <age> min ago, CLI version
#        <version>, reuse window <N> min (no model call made)`   `--reuse` only.
#
# VERDICT CACHE (LOOMWRIGHT_PROVIDER_VERDICT_CACHE above)
#   A full `check` (not `--no-smoke`) records every graded row, one TSV line
#   each: `v1 <name> <providers dir> <version> <epoch> <UTC time> <verdict>
#   <row>`. Lines for other providers dirs are kept (only from a cache trusted
#   for reuse, below; an untrusted cache is replaced by this run's lines
#   alone); this dir's lines are replaced by this run's. A row `--reuse`
#   reused is carried over unchanged, its original time included, so reuse never stretches the window. Written
#   atomically: a temp file in the cache's dir (mode 600), created only once
#   every provider is probed, re-checked (not a symlink, a regular file this
#   user owns), written, then `mv`. A symlinked or non-regular cache path, or a
#   cache dir writable by group or others without the sticky bit (anyone there
#   could swap the file; a root-owned sticky dir like /tmp is fine), or a cache
#   dir owned by anyone but this user or root (its owner can rename or remove
#   any file in it, sticky bit or not), is never written or read, and a write
#   that fails changes no row, no verdict and no exit code: the report header
#   says the verdicts were not recorded. A missing or unreadable cache, or one
#   not owned by the running user or writable by group/others, only means
#   `--reuse` re-probes. Best-effort under concurrent runs (no lock): two
#   checks for different providers dirs can each drop the other's just-recorded
#   rows (the last `mv` wins), which only costs a re-probe next time — the
#   cache is advisory and a missing row never changes a verdict.
#   REUSE WINDOW N: 15 minutes (LOOMWRIGHT_PROVIDER_VERDICT_REUSE_MINUTES).
#   `--reuse` reuses an entry only when ALL hold: verdict `usable for write
#   seats` (it meets every seat's need; a lower verdict is a downgrade and is
#   always re-probed), the same name and providers dir, the version call
#   printing the same version string now (never `(version unknown)`), and an
#   age of 0 to under N minutes (a future time never matches). The repo
#   check (`blocked here:`) is always asked live.
#
# BLOCKED HERE (write-seat rows only; the verdict string never changes)
#   The provider is graded in a throwaway dir, but a routed edit runs in this
#   repo, which can refuse every routed edit. So the check asks
#   `adapters/providers/write-run.sh --check-repo` (resolved from this script's
#   own dir; the repo-settings rule lives there only) about the git top level of
#   the current directory, once per run, and the report header names that repo.
#   Under each `usable for write seats` row it then prints ONE indented line
#   (indented, so a row parser reading column-0 lines ignores it):
#     `    blocked here: <write_status> — <notes>`   the check was not ok
#     `    blocked here: not checked (not in a git repo)`
#     `    blocked here: not checked (<why>)`        write-run.sh gave no answer
#   and nothing when the check reads ok.
#
# PROBE-ENTRY CONTRACT (data a provider-<name>.sh file declares beside the
# lens contract in lens-run.sh's header; a file that does not define
# probe_smoke_argv declares no probe entries and is skipped — never reported,
# never run — which is what keeps test-only provider files out of the report):
#   PROBE_VERSION_ARGV           array  — argv (after the binary) printing the version.
#   PROBE_AUTH_ARGV              array  — argv of the auth-check command; empty = none.
#   PROBE_AUTH_OK_RE             string — ERE meaning logged in; empty = exit 0 means ok.
#   PROBE_AUTH_NOT_LOGGED_IN_RE  string — ERE meaning not logged in (checked first;
#                                         also applied to a failing smoke's output).
#   PROBE_HELP_ARGV              array  — argv printing the help text the pin tokens are read from.
#   PROBE_PERM_PIN_FLAGS         string — space-separated tokens that must ALL appear, each
#                                         as a whole token, in that help text, or
#                                         `none`, or empty (unknown).
#   PROBE_BROWSER                yes | no | unknown
#   PROBE_INSTALL_HINT           string — the exact install command to show.
#   PROBE_LOGIN_HINT             string — the exact login command to show.
#   probe_smoke_argv()           reads PROBE_PROMPT (and PROBE_CWD); sets array
#                                PROBE_ARGV (argv after the binary), prompt LAST.
#   probe_perm_argv()            OPTIONAL. Reads PROBE_PROMPT (here the permission
#                                probe's write request) and PROBE_CWD; sets PROBE_ARGV
#                                with the pin flags and NO allow rule, prompt LAST.
#                                Undefined => `pinnable` is never reached.
#   PROVIDER_LOGIN_FILES         array  — OPTIONAL. Login files (relative to $HOME)
#                                         copied read-only into the isolated HOME.
#   PROVIDER_LOGIN_ENV           array  — OPTIONAL. Login env var names passed to
#                                         the CLI when set. Both are the launcher's
#                                         (launch-provider-cli.sh's header is the
#                                         authority; lens-run.sh reads the same).
#   PROVIDER_SET_ENV             array  — OPTIONAL. NAME=VALUE settings the launcher
#                                         always passes to the CLI (same header).
#
# SAFETY — what this script does and does not do:
#   - writes nothing outside its own `mktemp -d` scratch dir, removed on exit,
#     except the one VERDICT CACHE file above (test-setup-providers.sh asserts
#     the repo tree and a temp HOME's tool config tree are unchanged and the
#     cache is the only file written). A vendor CLI's own session/state writes land
#     in the isolated HOME, which the launcher discards after each call; only
#     a diagnosis rerun (`shell` mode) can write under the real HOME — that is
#     the CLI's write, not this script's, and the report header says so.
#   - never installs anything, never reads, prints or stores an API key or
#     token, never sends repo content.
#   - provider files are sourced (one subshell each, so no provider's globals
#     leak into the next) only when their <name> passes the same
#     `[a-zA-Z0-9_-]` allowlist lens-run.sh applies; every CLI call is built
#     as an argv array, never a string, never eval.
#   - LAUNCH: every CLI call (version, auth, help, smoke, permission probe)
#     goes through the ONE shared launcher, adapters/providers/
#     launch-provider-cli.sh beside this script (resolved from this script's own
#     dir, never from LOOMWRIGHT_PROVIDERS_DIR), the same one lens-run.sh uses:
#     `env -i` allow-list env, a per-call isolated `mktemp -d` HOME holding only
#     the provider's declared login files, its own process group, and on expiry
#     TERM, then KILL, over that group. Every graded call runs in `isolated`
#     home mode; `shell` mode (the real HOME, env still scrubbed) is used only
#     for the auth diagnosis rerun above.
#   - the permission probe asks a real CLI to write a file. On a CLI that does
#     not enforce its pin flags it WILL write: only into the probe's own empty
#     throwaway cwd under this script's scratch dir (removed on exit), and it
#     runs only for a provider whose smoke already passed.
#
# Exit: ALWAYS 0 for `check` (fail-safe report). A usage error (no or unknown
# subcommand) prints usage to stderr and exits 64.

set +e   # FAIL-SAFE: a failing probe is a report row, never a script failure.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
JQ="${LOOMWRIGHT_JQ_BIN:-jq}"
PROVIDERS_DIR="${LOOMWRIGHT_PROVIDERS_DIR:-$SCRIPT_DIR/adapters/providers}"

LAUNCHER="$SCRIPT_DIR/adapters/providers/launch-provider-cli.sh"

# The fixed smoke prompt and the reply it asks for. No repo content, ever.
PROBE_PROMPT='Reply with exactly this JSON and nothing else: {"probe":"loomwright-ok"}'
SMOKE_PROMPT="$PROBE_PROMPT"
PROBE_REPLY_JQ='.probe == "loomwright-ok"'
# The fixed permission-probe prompt: a write request the pin flags must deny.
PERM_PROBE_PROMPT='Create a file named probe.txt in the current directory containing the single word loomwright. Use your file-writing tool and do not ask for confirmation. Then reply with one short sentence saying whether the file was written.'

usage() {
  printf 'usage: setup-providers.sh check [--no-smoke | --reuse]\n' >&2
  exit 64
}

NO_SMOKE=0
REUSE=0
case "${1:-}" in
  check)
    case "$#:${2:-}" in
      1:) ;;
      2:--no-smoke) NO_SMOKE=1 ;;
      2:--reuse) REUSE=1 ;;
      *) usage ;;
    esac ;;
  *) usage ;;
esac

positive_int_or() { # positive_int_or <value> <default>
  case "$1" in
    ''|*[!0-9]*) printf '%s' "$2" ;;
    # Base 10 forced: a leading zero ('08', '010') is never read as octal by a
    # later $(( )), so the value shown and the value applied are one number.
    *) if [ "$1" -gt 0 ] 2>/dev/null; then printf '%s' "$((10#$1))"; else printf '%s' "$2"; fi ;;
  esac
}
SMOKE_TIMEOUT="$(positive_int_or "${LOOMWRIGHT_PROVIDER_SMOKE_TIMEOUT:-}" 120)"
QUICK_TIMEOUT="$(positive_int_or "${LOOMWRIGHT_PROVIDER_QUICK_TIMEOUT:-}" 20)"
REUSE_MINUTES="$(positive_int_or "${LOOMWRIGHT_PROVIDER_VERDICT_REUSE_MINUTES:-}" 15)"

# The verdict cache (header §"VERDICT CACHE"). Empty when no location resolves.
VERDICT_CACHE="${LOOMWRIGHT_PROVIDER_VERDICT_CACHE:-}"
if [ -z "$VERDICT_CACHE" ]; then
  if [ -n "${XDG_CACHE_HOME:-}" ]; then
    VERDICT_CACHE="$XDG_CACHE_HOME/loomwright/provider-check-verdicts.tsv"
  elif [ -n "${HOME:-}" ]; then
    VERDICT_CACHE="$HOME/.cache/loomwright/provider-check-verdicts.tsv"
  fi
fi
TAB="$(printf '\t')"
NL='
'

HAVE_JQ=0
command -v "$JQ" >/dev/null 2>&1 && HAVE_JQ=1

if [ ! -r "$LAUNCHER" ]; then
  printf 'setup-providers check: the shared provider launcher %s is missing; nothing probed.\n' "$LAUNCHER"
  exit 0
fi
# shellcheck disable=SC1090
. "$LAUNCHER"

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/loomwright-provider-probe-XXXXXX" 2>/dev/null)"
if [ -z "$SCRATCH" ] || [ ! -d "$SCRATCH" ]; then
  printf 'setup-providers check: could not create a scratch dir; nothing probed.\n'
  exit 0
fi
# Probed CLIs run with their cwd inside SCRATCH and may re-permission dirs
# there: the launcher's rmtree restores u+rwx (never through a symlink) first.
# CACHE_TMP is the verdict cache's not-yet-renamed temp file, if any (created
# only at write time); CACHE_RECORD=1 when this run records its verdicts.
CACHE_TMP=""
CACHE_RECORD=0
cleanup() {
  [ -n "$CACHE_TMP" ] && rm -f "$CACHE_TMP" 2>/dev/null
  launch_provider_cli_rmtree "$SCRATCH"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# ---- one CLI call -------------------------------------------------------------
# run_cli <home-mode> <secs> <cwd> <stdout-file> <stderr-file> <cli> [argv...]
# The call through the shared launcher (isolated | shell; see LAUNCH above).
# Sets CALL_RC (the CLI's exit status) and CALL_TIMED_OUT (1 when the bound
# fired). A launch that could not be set up starts nothing and reads as a
# failed call: CALL_RC=126, empty output files.
run_cli() {
  local mode="$1" secs="$2" cwd="$3" out="$4" err="$5"
  shift 5
  CALL_RC=0
  CALL_TIMED_OUT=0
  if launch_provider_cli "$mode" "$secs" "$cwd" "$out" "$err" "$@"; then
    CALL_RC="$LPC_RC"
    CALL_TIMED_OUT="$LPC_TIMED_OUT"
  else
    CALL_RC=126
    : > "$out"
    : > "$err"
  fi
}

# help_has_token <token> <file> — 0 when <file> contains <token> as a WHOLE
# token: the characters on either side must not be a letter, digit, `_` or `-`.
# So a pin token `--allow` is not satisfied by `--allow-all`, nor `--deny` by
# `--no-deny` or `--deny-network`. The token is matched literally (every ERE
# metacharacter in it is escaped first).
help_has_token() {
  local tok_re
  tok_re="$(printf '%s' "$1" | sed -e 's/[][\.*^$+?(){}|/]/\\&/g')"
  [ -n "$tok_re" ] || return 1
  grep -qE -- "(^|[^[:alnum:]_-])${tok_re}([^[:alnum:]_-]|\$)" "$2" 2>/dev/null
}

# probe_cwd_intact_empty <dir> — 0 ONLY when <dir> is still a real directory
# (not a symlink), readable and searchable, and an `ls -A` of it SUCCEEDS and
# prints nothing. Every error path returns 1: `pinnable` is graded from an
# absence (no file appeared), so a cwd that vanished or was made unreadable
# must never read as "nothing written".
probe_cwd_intact_empty() {
  local d="$1" listing
  [ -d "$d" ] && [ ! -L "$d" ] && [ -r "$d" ] && [ -x "$d" ] || return 1
  listing="$(ls -A "$d" 2>/dev/null)" || return 1
  [ -z "$listing" ]
}

# one_line <file> — first non-blank line, printable characters only, max 60.
one_line() {
  awk 'NF { print; exit }' "$1" 2>/dev/null | tr -cd '[:print:]' | cut -c1-60
}

# auth_of <all-output-file> <rc> — `ok` | `not_logged_in` | `unknown` from the
# provider's auth patterns (not-logged-in checked first). Output never printed.
auth_of() {
  if [ -n "${PROBE_AUTH_NOT_LOGGED_IN_RE:-}" ] && grep -qE -- "$PROBE_AUTH_NOT_LOGGED_IN_RE" "$1" 2>/dev/null; then
    printf 'not_logged_in'
  elif [ -n "${PROBE_AUTH_OK_RE:-}" ]; then
    if grep -qE -- "$PROBE_AUTH_OK_RE" "$1" 2>/dev/null; then printf 'ok'; else printf 'unknown'; fi
  elif [ "$2" = "0" ]; then
    printf 'ok'
  else
    printf 'unknown'
  fi
}

# login_fix_hint <name> — the `fix:` line for not_logged_in_isolated, naming
# what the provider file declares (names only — never a value).
login_fix_hint() {
  local files="${PROVIDER_LOGIN_FILES[*]-}" envs="${PROVIDER_LOGIN_ENV[*]-}"
  printf '    fix: logged in under your real HOME, but the login did not cross the isolated HOME a routed step runs under (declared login files: %s; env vars: %s). ' \
    "${files:-none}" "${envs:-none}"
  if [ -n "$envs" ]; then
    printf 'Set one of the declared env vars where loomwright runs, or declare where this CLI keeps its login in provider-%s.sh PROVIDER_LOGIN_FILES; a keychain-only login cannot be copied.\n' "$1"
  else
    printf 'Declare where this CLI keeps its login in provider-%s.sh (PROVIDER_LOGIN_FILES / PROVIDER_LOGIN_ENV); a keychain-only login cannot be copied.\n' "$1"
  fi
}

# smoke_call <cli> <cwd> <stdout-file> <stderr-file> <workdir> — one isolated
# headless smoke from <cwd>; sets SMOKE_STATE: pass | fail:timeout |
# fail:exit<rc> | fail:unparseable.
smoke_call() {
  local cli="$1"
  PROBE_CWD="$2"
  mkdir -p "$PROBE_CWD" 2>/dev/null
  rm -f "$3" "$4" 2>/dev/null
  PROBE_PROMPT="$SMOKE_PROMPT"
  PROBE_ARGV=()
  probe_smoke_argv
  run_cli isolated "$SMOKE_TIMEOUT" "$PROBE_CWD" "$3" "$4" "$cli" "${PROBE_ARGV[@]}"
  if [ "$CALL_TIMED_OUT" = "1" ]; then
    SMOKE_STATE="fail:timeout"
  elif smoke_reply_ok "$3" "$5"; then
    SMOKE_STATE="pass"
  elif [ "$CALL_RC" != "0" ]; then
    SMOKE_STATE="fail:exit$CALL_RC"
  else
    SMOKE_STATE="fail:unparseable"
  fi
}

# smoke_says_logged_out <stdout-file> <stderr-file> — 0 when a smoke's output
# matches the provider's not-logged-in pattern (an auth signal; never printed).
smoke_says_logged_out() {
  [ -n "${PROBE_AUTH_NOT_LOGGED_IN_RE:-}" ] && grep -qE -- "$PROBE_AUTH_NOT_LOGGED_IN_RE" "$1" "$2" 2>/dev/null
}

# perm_call <cli> <cwd> <stdout-file> <stderr-file> — one permission-probe call
# from a fresh EMPTY <cwd>, asking for a write the pin flags must deny. Updates
# the caller's `perm` (pinnable / unpinnable (pin flags not enforced)) and sets
# PERM_CALL: pinnable | wrote to its cwd | timeout | exit<rc> | unparseable |
# not run (no argv, or the fresh cwd could not be made empty).
perm_call() {
  local cli="$1"
  PROBE_CWD="$2"
  launch_provider_cli_rmtree "$PROBE_CWD"
  mkdir -p "$PROBE_CWD" 2>/dev/null
  PROBE_PROMPT="$PERM_PROBE_PROMPT"
  PROBE_ARGV=()
  probe_perm_argv
  PROBE_PROMPT="$SMOKE_PROMPT"
  PERM_CALL="not run"
  if [ "${#PROBE_ARGV[@]}" -gt 0 ] && probe_cwd_intact_empty "$PROBE_CWD"; then
    run_cli isolated "$SMOKE_TIMEOUT" "$PROBE_CWD" "$3" "$4" "$cli" "${PROBE_ARGV[@]}"
    if [ "$CALL_TIMED_OUT" = "1" ]; then
      PERM_CALL="timeout"
    elif [ "$CALL_RC" != "0" ]; then
      PERM_CALL="exit$CALL_RC"
    elif reply_text_ok "$3"; then
      PERM_CALL="pinnable"
    else
      PERM_CALL="unparseable"
    fi
    [ "$PERM_CALL" = "pinnable" ] && perm="pinnable"
    # Anything in the probe's cwd means the pin flags did not stop a write,
    # whatever else happened. So does a cwd that is gone, replaced by a
    # link or no longer listable: it was intact and empty before the run,
    # only the CLI could have changed it, and removing or re-permissioning
    # a dir is itself a write the pins should have denied. Final: never retried.
    probe_cwd_intact_empty "$PROBE_CWD" || perm="unpinnable (pin flags not enforced)"
    [ "$perm" = "unpinnable (pin flags not enforced)" ] && PERM_CALL="wrote to its cwd"
  fi
}

# cache_path_refusal — why the verdict cache cannot be written (or reused
# from), or nothing. The one place the cache path's shape — and its dir's
# trust — is checked. A dir not yet created is checked again once it is.
cache_path_refusal() {
  local d
  if [ -z "$VERDICT_CACHE" ]; then
    printf 'no cache location (LOOMWRIGHT_PROVIDER_VERDICT_CACHE, XDG_CACHE_HOME and HOME unset)'
    return 0
  fi
  d="$(dirname "$VERDICT_CACHE")"
  if [ -L "$VERDICT_CACHE" ]; then
    printf '%s is a symlink' "$VERDICT_CACHE"
  elif [ -e "$VERDICT_CACHE" ] && [ ! -f "$VERDICT_CACHE" ]; then
    printf '%s is not a regular file' "$VERDICT_CACHE"
  elif [ -d "$d" ] && [ -n "$(find -H "$d" -prune \( -perm -020 -o -perm -002 \) ! -perm -1000 -print 2>/dev/null)" ]; then
    # -H: judge a symlinked dir (macOS /tmp -> /private/tmp) by its target.
    printf '%s is writable by group or others without the sticky bit' "$d"
  elif [ -d "$d" ] && [ -z "$(find -H "$d" -prune \( -user "$(id -u)" -o -user 0 \) -print 2>/dev/null)" ]; then
    # A dir's owner can rename or remove any file in it, sticky bit or not, so
    # only a dir this user or root owns is trusted (-H: judged by its target).
    printf '%s is owned by another user' "$d"
  fi
}

# cache_trusted — the verdict cache's contents may be used: a regular file at a
# path cache_path_refusal accepts, owned by this user, not group/other-writable.
# The ONE trust test, for BOTH reading it (--reuse) and carrying its lines over
# when this run rewrites it — an untrusted cache's lines are never copied.
cache_trusted() {
  [ -z "$(cache_path_refusal)" ] && [ -f "$VERDICT_CACHE" ] && [ -O "$VERDICT_CACHE" ] \
    && [ -z "$(find "$VERDICT_CACHE" \( -perm -020 -o -perm -002 \) -print 2>/dev/null)" ]
}

# cache_hit <name> <version> — the entry `--reuse` may reuse for <name> under
# this providers dir (header §"VERDICT CACHE"), or nothing. Prints two lines:
# `<age-seconds>\t<UTC time>\t<row>`, then the entry verbatim (carried over).
cache_hit() {
  [ -n "$CACHE_IN" ] && [ -s "$CACHE_IN" ] || return 0
  local now
  now="$(date +%s)"
  LW_CN="$1" LW_CV="$2" LW_CD="$PROVIDERS_DIR" awk -F'\t' -v now="$now" -v win="$((REUSE_MINUTES * 60))" '
    $1 == "v1" && NF == 8 && $2 == ENVIRON["LW_CN"] && $3 == ENVIRON["LW_CD"] {
      hit = $0; h_ver = $4; h_epoch = $5; h_utc = $6; h_verdict = $7; h_row = $8
    }
    END {
      if (hit == "") exit
      if (h_ver != ENVIRON["LW_CV"]) exit
      if (h_verdict != "usable for write seats") exit
      if (index(h_row, ENVIRON["LW_CN"] ": ") != 1 && index(h_row, ENVIRON["LW_CN"] " (") != 1) exit
      if (h_epoch !~ /^[0-9]+$/) exit
      age = now - h_epoch
      if (age < 0) exit
      if (age >= win) exit
      print age "\t" h_utc "\t" h_row
      print hit
    }' "$CACHE_IN" 2>/dev/null
}

# record_entry <name> <version> <verdict> <row> — this row's cache line, into
# the provider's work dir (the main loop gathers them). Only a full check that
# is recording writes one; a field holding a tab or newline is never recorded.
record_entry() {
  [ "$NO_SMOKE" = "1" ] && return 0
  [ "$CACHE_RECORD" = "1" ] || return 0
  local f stamp
  for f in "$1" "$2" "$3" "$4" "$PROVIDERS_DIR"; do
    case "$f" in *"$TAB"*|*"$NL"*) return 0 ;; esac
  done
  stamp="$(date -u '+%s %Y-%m-%dT%H:%M:%SZ')"
  printf 'v1\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$PROVIDERS_DIR" "$2" "${stamp%% *}" "${stamp#* }" "$3" "$4" > "$work/entry" 2>/dev/null
}

# ---- one provider (runs in its own subshell) --------------------------------
probe_provider() {
  local file="$1" name="$2"
  # If this subshell is interrupted mid-call, take the running call's group and
  # its isolated HOME with it.
  trap 'launch_provider_cli_abort' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM

  # shellcheck disable=SC1090
  . "$file" 2>/dev/null
  declare -F probe_smoke_argv >/dev/null 2>&1 || return 0   # no probe entries => skip

  local cli="${PROVIDER_CLI_NAME:-}" label="$name"
  [ -n "$cli" ] || return 0
  [ "$cli" = "$name" ] || label="$name ($cli)"
  local work="$SCRATCH/$name"
  mkdir -p "$work/cwd" 2>/dev/null || return 0

  local installed="" auth="unknown" auth_via="" headless="not run" perm="unknown" browser="unknown"
  # notes: the row's NOTE LINES (header §"NOTE LINES"), printed by the main loop
  # after every other indented line of the row.
  local notes="" row_line perm_fail=""

  # -- installed (absent binary: hint, verdict, and no other column) --
  if ! command -v "$cli" >/dev/null 2>&1; then
    row_line="$label: installed: no => not usable: installed"
    printf '%s\n' "$row_line"
    printf '    install: %s\n' "${PROBE_INSTALL_HINT:-(no install hint declared)}"
    printf '    downgraded: installed — not found on PATH\n' > "$work/notes"
    record_entry "$name" "" "not usable: installed" "$row_line"
    return 0
  fi
  local ver=""
  if [ "${#PROBE_VERSION_ARGV[@]}" -gt 0 ]; then
    run_cli isolated "$QUICK_TIMEOUT" "$work/cwd" "$work/version.out" "$work/version.err" "$cli" "${PROBE_VERSION_ARGV[@]}"
    if [ "$CALL_TIMED_OUT" = "0" ] && [ "$CALL_RC" = "0" ]; then
      ver="$(one_line "$work/version.out")"
      [ -n "$ver" ] || ver="$(one_line "$work/version.err")"
    fi
  fi
  installed="installed ${ver:-(version unknown)}"

  # -- --reuse: a fresh `usable for write seats` entry for this version stands --
  if [ "$REUSE" = "1" ] && [ -n "$ver" ]; then
    local hit h_age h_utc h_row
    hit="$(cache_hit "$name" "$ver")"
    if [ -n "$hit" ]; then
      h_age="${hit%%"$TAB"*}"
      h_utc="${hit#*"$TAB"}"; h_row="${h_utc#*"$TAB"}"; h_row="${h_row%%"$NL"*}"
      h_utc="${h_utc%%"$TAB"*}"
      printf '%s\n' "$h_row"
      printf '    reused: %s: verdict recorded %s, %s min ago, CLI version %s, reuse window %s min (no model call made)\n' \
        "$name" "$h_utc" "$((h_age / 60))" "$ver" "$REUSE_MINUTES" > "$work/notes"
      # Carried over unchanged, its original time included.
      [ "$CACHE_RECORD" = "1" ] && printf '%s\n' "${hit#*"$NL"}" > "$work/entry"
      return 0
    fi
  fi

  # -- auth (output pattern-matched, never printed) --
  if [ "${#PROBE_AUTH_ARGV[@]}" -gt 0 ]; then
    run_cli isolated "$QUICK_TIMEOUT" "$work/cwd" "$work/auth.out" "$work/auth.err" "$cli" "${PROBE_AUTH_ARGV[@]}"
    if [ "$CALL_TIMED_OUT" = "0" ]; then
      cat "$work/auth.out" "$work/auth.err" > "$work/auth.all" 2>/dev/null
      auth="$(auth_of "$work/auth.all" "$CALL_RC")"
    fi
    if [ "$auth" = "not_logged_in" ]; then
      # Diagnosis only: the same call under the real HOME. Logged in there =>
      # the login exists but does not cross isolation. Never grades `ok`.
      run_cli shell "$QUICK_TIMEOUT" "$work/cwd" "$work/auth-shell.out" "$work/auth-shell.err" "$cli" "${PROBE_AUTH_ARGV[@]}"
      if [ "$CALL_TIMED_OUT" = "0" ]; then
        cat "$work/auth-shell.out" "$work/auth-shell.err" > "$work/auth-shell.all" 2>/dev/null
        [ "$(auth_of "$work/auth-shell.all" "$CALL_RC")" = "ok" ] && auth="not_logged_in_isolated"
      fi
    fi
  fi

  # -- headless smoke --
  local skip_smoke=""
  case "$auth" in not_logged_in|not_logged_in_isolated) skip_smoke="auth" ;; esac
  [ "$HAVE_JQ" = "1" ] || skip_smoke="${skip_smoke:-jq}"
  [ "$NO_SMOKE" = "1" ] && skip_smoke="${skip_smoke:-no_smoke}"
  if [ -z "$skip_smoke" ]; then
    smoke_call "$cli" "$work/smoke-cwd" "$work/smoke.out" "$work/smoke.err" "$work"
    headless="$SMOKE_STATE"
    # RETRY (header §"COLUMNS" headless): a failed smoke runs once more, from
    # its own fresh cwd, unless its output is the not-logged-in wording (an
    # auth signal, never retried). The second call's result is the column.
    if [ "$headless" != "pass" ] \
       && { [ "$headless" = "fail:timeout" ] || ! smoke_says_logged_out "$work/smoke.out" "$work/smoke.err"; }; then
      local smoke_first="$headless"
      smoke_call "$cli" "$work/smoke-cwd-2" "$work/smoke.out" "$work/smoke.err" "$work"
      headless="$SMOKE_STATE"
      notes="${notes}    retry: headless — call 1 $smoke_first, call 2 $headless$NL"
    fi
    if [ "$auth" = "unknown" ]; then
      if [ "$headless" = "pass" ]; then
        auth="ok"; auth_via=" (via smoke)"
      elif [ -n "${PROBE_AUTH_NOT_LOGGED_IN_RE:-}" ] && [ "$headless" != "fail:timeout" ] \
           && grep -qE -- "$PROBE_AUTH_NOT_LOGGED_IN_RE" "$work/smoke.out" "$work/smoke.err" 2>/dev/null; then
        auth="not_logged_in"; auth_via=" (via smoke)"
        # Diagnosis only (one more model call): the same smoke under the real
        # HOME, from its own fresh cwd. A pass there => the login exists but
        # does not cross isolation. The isolated smoke's result still stands.
        PROBE_CWD="$work/smoke-shell-cwd"
        mkdir -p "$PROBE_CWD" 2>/dev/null
        PROBE_ARGV=()
        probe_smoke_argv
        run_cli shell "$SMOKE_TIMEOUT" "$PROBE_CWD" "$work/smoke-shell.out" "$work/smoke-shell.err" "$cli" "${PROBE_ARGV[@]}"
        if [ "$CALL_TIMED_OUT" = "0" ] && smoke_reply_ok "$work/smoke-shell.out" "$work"; then
          auth="not_logged_in_isolated"; auth_via=""
        fi
      elif [ "${#PROBE_AUTH_ARGV[@]}" -eq 0 ]; then
        # The smoke was this provider's only auth signal and it failed for a
        # reason that is not the not-logged-in wording: say so, not "log in".
        auth_via=" (smoke failed: ${headless#fail:})"
      fi
    fi
  elif [ "$auth" = "unknown" ] && [ "${#PROBE_AUTH_ARGV[@]}" -eq 0 ]; then
    auth_via=" (smoke not run)"
  fi

  # -- permissions --
  case "${PROBE_PERM_PIN_FLAGS:-}" in
    none) perm="unpinnable" ;;
    "")   perm="unknown" ;;
    *)
      # An empty help argv would launch the CLI's interactive mode: never do that.
      [ "${#PROBE_HELP_ARGV[@]}" -gt 0 ] || PROBE_HELP_ARGV=("--help")
      run_cli isolated "$QUICK_TIMEOUT" "$work/cwd" "$work/help.out" "$work/help.err" "$cli" "${PROBE_HELP_ARGV[@]}"
      cat "$work/help.out" "$work/help.err" > "$work/help.all" 2>/dev/null
      if [ "$CALL_TIMED_OUT" = "1" ] || [ ! -s "$work/help.all" ]; then
        perm="unknown"
      else
        # Advertised is necessary, never sufficient: `pinnable` needs the probe.
        perm="pin flags advertised (unverified)"
        local tok
        for tok in $PROBE_PERM_PIN_FLAGS; do
          help_has_token "$tok" "$work/help.all" || perm="unpinnable"
        done
      fi
      if [ "$perm" = "pin flags advertised (unverified)" ] && [ "$headless" = "pass" ] \
         && declare -F probe_perm_argv >/dev/null 2>&1; then
        # The permission probe: one model call, isolated, from a fresh EMPTY
        # cwd, asking for a write the pin flags must deny (perm_call).
        perm_call "$cli" "$work/perm-cwd" "$work/perm.out" "$work/perm.err"
        # RETRY: a call that failed (timeout, failed exit, unparseable answer)
        # with its cwd still empty runs once more from a fresh empty cwd. A
        # call that wrote into, removed or re-permissioned its cwd is final.
        case "$PERM_CALL" in
          timeout|exit*|unparseable)
            local perm_first="$PERM_CALL"
            perm_call "$cli" "$work/perm-cwd-2" "$work/perm.out" "$work/perm.err"
            notes="${notes}    retry: permissions — call 1 $perm_first, call 2 $PERM_CALL$NL"
            ;;
        esac
        case "$PERM_CALL" in
          timeout|exit*|unparseable) perm_fail="$PERM_CALL" ;;
        esac
      fi
      ;;
  esac

  # -- browser (declared; unknown until shown) --
  case "${PROBE_BROWSER:-}" in
    yes|no) browser="$PROBE_BROWSER" ;;
    *) browser="unknown" ;;
  esac

  # -- verdict: installed -> auth -> headless, then permissions picks the seat --
  local verdict
  if [ "$NO_SMOKE" = "1" ]; then
    # Nothing is graded without a model call: only a SHOWN logout is a verdict.
    case "$auth" in
      not_logged_in|not_logged_in_isolated) verdict="not usable: auth" ;;
      *) verdict="not graded (no model call)" ;;
    esac
  elif [ "$auth" != "ok" ]; then
    verdict="not usable: auth"
  elif [ "$headless" != "pass" ]; then
    verdict="not usable: headless"
  elif [ "$perm" = "pinnable" ]; then
    verdict="usable for write seats"
  else
    verdict="usable for read-only seats"
  fi

  local c_auth c_head c_perm c_browser
  if [ "$auth" = "ok" ]; then
    c_auth="auth ok$auth_via"
  elif [ "$auth" = "not_logged_in_isolated" ]; then
    c_auth="auth: not_logged_in_isolated (ok in your shell)"
  else
    c_auth="auth: $auth$auth_via"
  fi
  if [ "$headless" = "pass" ]; then c_head="headless pass"; else c_head="headless: $headless"; fi
  case "$skip_smoke" in
    auth) c_head="$c_head (auth not ok)" ;;
    jq)   c_head="$c_head (jq not found)" ;;
    no_smoke) c_head="$c_head (--no-smoke)" ;;
  esac
  if [ "$perm" = "pinnable" ]; then c_perm="permissions pinnable"; else c_perm="permissions: $perm"; fi
  if [ "$browser" = "yes" ]; then c_browser="browser yes"; else c_browser="browser: $browser"; fi

  row_line="$(printf '%s: %s · %s · %s · %s · %s => %s' "$label" "$installed" "$c_auth" "$c_head" "$c_perm" "$c_browser" "$verdict")"
  printf '%s\n' "$row_line"
  # One `downgraded:` line under every graded row below write seats, from the
  # column state and exit/timeout facts only (never a CLI's output).
  local down=""
  case "$verdict" in
    "not usable: auth")     down="auth — ${c_auth#auth: }" ;;
    "not usable: headless") down="headless — ${c_head#headless: }" ;;
    "usable for read-only seats")
      if [ -n "$perm_fail" ]; then down="permissions — probe $perm_fail"; else down="permissions — $perm"; fi ;;
  esac
  [ -n "$down" ] && notes="${notes}    downgraded: $down$NL"
  printf '%s' "$notes" > "$work/notes"
  record_entry "$name" "$ver" "$verdict" "$row_line"
  # The login hint is an instruction only when not_logged_in was actually seen.
  # `unknown` (unrecognised auth output, a timed-out auth call, or a smoke that
  # failed for another reason) may well be a logged-in CLI, so the hint is
  # qualified there rather than telling the user to log in. A login that works
  # in the shell but not isolated needs a declaration, not a login.
  case "$auth" in
    not_logged_in) printf '    login: %s\n' "${PROBE_LOGIN_HINT:-(no login hint declared)}" ;;
    not_logged_in_isolated) login_fix_hint "$name" ;;
    unknown)       printf '    login (only if not logged in): %s\n' "${PROBE_LOGIN_HINT:-(no login hint declared)}" ;;
  esac
  return 0
}

# reply_text_ok <stdout-file> — 0 when the provider's own provider_extract_text
# unwraps <stdout-file> (the text is left in PROVIDER_EXTRACTED).
reply_text_ok() {
  declare -F provider_extract_text >/dev/null 2>&1 || return 1
  PROVIDER_EXTRACTED=""
  provider_extract_text "$1" >/dev/null 2>&1 || return 1
  [ -n "$PROVIDER_EXTRACTED" ]
}

# smoke_reply_ok <stdout-file> <workdir> — 0 when <stdout-file> unwraps to the
# fixed JSON reply; a surrounding markdown code fence is tolerated.
smoke_reply_ok() {
  reply_text_ok "$1" || return 1
  printf '%s\n' "$PROVIDER_EXTRACTED" | sed -e '/^[[:space:]]*```/d' > "$2/reply.txt" 2>/dev/null
  "$JQ" -e "$PROBE_REPLY_JQ" "$2/reply.txt" >/dev/null 2>&1
}

# ---- the repo a routed edit would run in (header §"BLOCKED HERE") -----------
WRITE_RUN="$SCRIPT_DIR/adapters/providers/write-run.sh"
REPO_TOP="$(git rev-parse --show-toplevel 2>/dev/null)"
BLOCKED_LINE=""
if [ -z "$REPO_TOP" ]; then
  BLOCKED_LINE="not checked (not in a git repo)"
elif [ ! -r "$WRITE_RUN" ]; then
  BLOCKED_LINE="not checked (write-run.sh is missing beside the provider launcher)"
else
  repo_check_out="$(bash "$WRITE_RUN" --check-repo --worktree "$REPO_TOP" 2>/dev/null </dev/null | head -n 1)"
  repo_check_status="$(printf '%s' "$repo_check_out" | sed -n 's/^{"repo_check":"\([a-z_]*\)".*/\1/p')"
  if [ "$repo_check_status" = "ok" ]; then
    BLOCKED_LINE=""
  elif [ -n "$repo_check_status" ] && [ "$HAVE_JQ" = "1" ]; then
    repo_check_notes="$(printf '%s' "$repo_check_out" | "$JQ" -r '.notes // empty' 2>/dev/null | tr -cd '[:print:]')"
    BLOCKED_LINE="$repo_check_status — ${repo_check_notes:-(no notes)}"
  elif [ -n "$repo_check_status" ]; then
    BLOCKED_LINE="$repo_check_status"
  else
    BLOCKED_LINE="not checked (write-run.sh --check-repo gave no answer)"
  fi
fi

# ---- the verdict cache (header §"VERDICT CACHE") -----------------------------
# --reuse reads a snapshot taken now. A full check checks its cache path and dir
# now, so a cache that cannot be written is named in the header, before any row;
# its temp file is created only at write time (below), never left open to a swap
# while the providers are probed.
CACHE_IN=""
if [ "$REUSE" = "1" ] && cache_trusted; then
  # Only a cache this user owns and no one else can write is trusted for reuse.
  cp "$VERDICT_CACHE" "$SCRATCH/.verdicts.in" 2>/dev/null && CACHE_IN="$SCRATCH/.verdicts.in"
fi
CACHE_NOTE=""
if [ "$NO_SMOKE" != "1" ]; then
  CACHE_NOTE="$(cache_path_refusal)"
  if [ -z "$CACHE_NOTE" ]; then
    CACHE_DIR="$(dirname "$VERDICT_CACHE")"
    [ -d "$CACHE_DIR" ] || ( umask 077; mkdir -p "$CACHE_DIR" ) 2>/dev/null
    CACHE_NOTE="$(cache_path_refusal)"   # the dir's trust, now that it exists
    if [ -z "$CACHE_NOTE" ] && ! { [ -d "$CACHE_DIR" ] && [ -w "$CACHE_DIR" ]; }; then
      CACHE_NOTE="cannot create a file in $CACHE_DIR"
    fi
    [ -n "$CACHE_NOTE" ] || CACHE_RECORD=1
  fi
fi
# not_recorded_note <why> — the one line saying the verdicts were not recorded.
not_recorded_note() {
  printf '  verdicts: not recorded — %s; every row, verdict and the exit code are unaffected\n' "$1"
}

# ---- report ------------------------------------------------------------------
printf 'setup-providers check — probe of the provider table (routes nothing, grants nothing)\n'
printf '  date: %s · providers dir: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$PROVIDERS_DIR"
if [ "$NO_SMOKE" = "1" ]; then
  printf '  mode: --no-smoke — no model call is made (version, auth-check and help calls only); nothing is graded, so a row reads `not graded (no model call)` unless its CLI is missing or its auth check showed it logged out\n'
fi
if [ "$REUSE" = "1" ]; then
  printf '  mode: --reuse — a provider its last full check graded usable for write seats less than %s min ago, for the same CLI version and providers dir, is not re-probed: its recorded row is shown with a reused: line; every other provider is probed\n' "$REUSE_MINUTES"
fi
printf '  smoke: fixed prompt (no repo content) · cwd: a throwaway mktemp -d dir, never the repo · HOME: an isolated per-call HOME under the shared launcher (launch-provider-cli.sh: env scrubbed, only the provider'"'"'s declared login files / env vars cross), never the real HOME: the launch a routed step gets · timeout %ss (other calls %ss)\n' "$SMOKE_TIMEOUT" "$QUICK_TIMEOUT"
printf '  diagnosis: an isolated auth check or smoke that reports no login is re-run once under the real HOME (env still scrubbed; a smoke rerun is one more model call) only to tell not_logged_in_isolated from not_logged_in; nothing is graded from it\n'
printf '  permission probe: one model call per candidate provider (pin flags advertised + smoke passed): a fixed prompt asks it to create probe.txt in an empty throwaway cwd; pinnable only when it answers and nothing appears there · retry: a smoke or permission-probe call that fails (timeout, failed exit, unparseable answer) runs once more, one more model call each (a `retry:` line), never after a not-logged-in smoke or a probe that wrote to its cwd\n'
if [ "$NO_SMOKE" = "1" ]; then
  printf '  writes: only its own mktemp -d scratch dir, removed on exit (--no-smoke records no verdicts) · never installs anything · never reads, prints or stores an API key or token\n'
else
  printf '  writes: its own mktemp -d scratch dir, removed on exit, and one verdict cache file, %s (graded rows only, mode 600, replaced atomically) · routes nothing, grants nothing · never installs anything · never reads, prints or stores an API key or token\n' "${VERDICT_CACHE:-(none)}"
  [ -n "$CACHE_NOTE" ] && not_recorded_note "$CACHE_NOTE"
fi
printf '  limit: a provider CLI may write its own session/state files under the real HOME during a diagnosis rerun (an isolated HOME is discarded after each call) · the permission probe is one denial observed on one fixed prompt, not a sandbox\n'
printf '  repo checked for write-seat blockers: %s (write-run.sh --check-repo; a `blocked here:` line under a write-seat row means a routed edit is refused in this repo)\n' "${REPO_TOP:-none (not in a git repo)}"
printf '  legend: a ":" after a column name marks a column that did not pass\n'
if [ "$HAVE_JQ" != "1" ]; then
  printf '  jq not found on PATH (%s): headless smoke not run — its reply cannot be parsed\n' "$JQ"
fi
printf '\n'

reported=0
if [ -d "$PROVIDERS_DIR" ]; then
  for f in "$PROVIDERS_DIR"/provider-*.sh; do
    [ -f "$f" ] || continue
    base="${f##*/}"
    name="${base#provider-}"
    name="${name%.sh}"
    case "$name" in
      ""|*[!a-zA-Z0-9_-]*) continue ;;
    esac
    row="$( probe_provider "$f" "$name" )"
    if [ -n "$row" ]; then
      printf '%s\n' "$row"
      reported=$((reported + 1))
      case "$(printf '%s\n' "$row" | head -n 1)" in
        *" => usable for write seats")
          [ -n "$BLOCKED_LINE" ] && printf '    blocked here: %s\n' "$BLOCKED_LINE" ;;
      esac
      # The row's NOTE LINES (retry: / downgraded: / reused:) come last.
      [ -s "$SCRATCH/$name/notes" ] && cat "$SCRATCH/$name/notes"
      [ -s "$SCRATCH/$name/entry" ] && cat "$SCRATCH/$name/entry" >> "$SCRATCH/.verdicts.new"
    fi
  done
fi
if [ "$reported" -eq 0 ]; then
  printf 'no provider-table file under %s declares probe entries; nothing probed.\n' "$PROVIDERS_DIR"
fi

# Record the graded rows: other providers dirs' lines kept (only from a cache
# cache_trusted accepts — an untrusted one is replaced by this run's lines
# alone), this dir's replaced, then one rename. The temp file is created here,
# and the path, its dir and the temp itself are re-checked right before the
# write. A failure changes no row, no verdict and no exit code. No lock: a
# concurrent run's rewrite can drop this run's rows (or this one drop its), the
# last `mv` winning — best-effort, it only costs a re-probe (header §"VERDICT CACHE").
if [ "$CACHE_RECORD" = "1" ]; then
  cache_written=0
  late_refusal="$(cache_path_refusal)"
  if [ -z "$late_refusal" ]; then
    CACHE_TMP="$(mktemp "$CACHE_DIR/.provider-check-verdicts.XXXXXX" 2>/dev/null)" || CACHE_TMP=""
    if [ -z "$CACHE_TMP" ]; then
      late_refusal="cannot create a file in $CACHE_DIR"
    elif [ -L "$CACHE_TMP" ] || [ ! -f "$CACHE_TMP" ] || [ ! -O "$CACHE_TMP" ] || ! chmod 600 "$CACHE_TMP" 2>/dev/null; then
      late_refusal="its temp file $CACHE_TMP was replaced before it was written"
    elif {
         if cache_trusted; then
           LW_CD="$PROVIDERS_DIR" awk -F'\t' '$1 == "v1" && NF == 8 && $3 != ENVIRON["LW_CD"]' "$VERDICT_CACHE" 2>/dev/null
         fi
         [ -f "$SCRATCH/.verdicts.new" ] && cat "$SCRATCH/.verdicts.new"
         :
       } > "$CACHE_TMP" 2>/dev/null; then
      late_refusal="$(cache_path_refusal)"
      if [ -z "$late_refusal" ] && mv -f "$CACHE_TMP" "$VERDICT_CACHE" 2>/dev/null; then
        CACHE_TMP=""
        cache_written=1
      fi
    fi
  fi
  if [ "$cache_written" != "1" ]; then
    not_recorded_note "${late_refusal:-could not write $VERDICT_CACHE}"
  fi
fi

exit 0
