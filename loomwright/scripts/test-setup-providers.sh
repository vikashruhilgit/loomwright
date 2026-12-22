#!/usr/bin/env bash
# test-setup-providers.sh — stub-backed self-tests for setup-providers.sh
# `check`. Fake CLIs on PATH plus a temp providers dir (LOOMWRIGHT_PROVIDERS_DIR)
# drive every case, the convention test-lens-run.sh uses; the real provider
# dir is only READ (case T, the table contract), never written, so a
# concurrent test-lens-run.sh / test-lens-compare.sh cannot collide with it.
#
# Every engine run gets a temp HOME (holding a fake tool config tree), its own
# TMPDIR, and the fake CLIs first on PATH. Each fake CLI is baked at generation
# time and records what it saw (smoke ran, cwd, HOME, prompt, pids) under this
# run's $TMP/marks — never a machine-wide name match.
#
# Covers:
#   W. write-containment (AC3): repo `git status --porcelain` before = after
#      (a concurrent test-lens-run.sh's transient teststub file excluded),
#      the temp HOME tree (incl. its tool config tree) byte-identical, the
#      engine's own scratch dir gone (its TMPDIR is empty again), exit 0, and
#      the verdict cache (pointed under $TMP) the only file written outside it
#   RT. one retry: a smoke failing once then passing -> `headless pass` with a
#      `retry:` line; a permission probe failing once (cwd empty) then refusing
#      -> `permissions pinnable`; a probe that wrote / re-permissioned / removed
#      its cwd and a smoke with the not-logged-in wording are never retried
#      (call counts recorded by the stubs)
#   D. `downgraded: <column> — <raw reason>`: exactly one under every row below
#      write seats, none under a write-seat row or a `--no-smoke` not graded row;
#      a fail-both smoke names `headless` + `fail:exit1`, a fail-both probe
#      `permissions` + `probe exit3`; the CLI's own output is never quoted
#   RU. check --reuse: a fresh write-seat entry for the same version is reused (no
#      smoke, no probe, the recorded row, a `reused:` line, entry carried over
#      with its original time); a read-only entry, an expired / future / other-
#      version / other-providers-dir entry, a non-default window, a missing or
#      unparseable cache, and `check` with no flag all re-probe
#   CW. the cache is written via temp file + mv, mode 600, no temp left; a
#      symlinked path (target untouched, link kept, never read) or an unwritable
#      dir, a group/other-writable non-sticky dir, or a dir another non-root user
#      owns changes no row and exits 0 with one `verdicts: not recorded` header
#      note; a user-owned or root-owned (/tmp) sticky dir is accepted
#   A. absent binary -> `installed: no`, install hint, `not usable: installed`
#   P. installed + auth ok + headless pass + pin tokens advertised + the
#      permission probe REFUSED (no file in its cwd) -> `permissions pinnable`,
#      browser yes, `usable for write seats`; the probe ran isolated, from an
#      empty throwaway cwd under the engine's scratch dir (removed after), with
#      the fixed write-request prompt LAST
#   Q. permission probe (AC5): a CLI that IGNORES its pin flags and writes the
#      file -> `permissions: unpinnable (pin flags not enforced)`, never write
#      seats; so does one that writes and then makes its cwd unreadable
#      (chmod 000) or removes it (the evidence dir must be intact to read
#      "empty" as a denial; W still sees the chmod-000 dir cleaned up); tokens advertised but no probe_perm_argv, or a failing smoke (the
#      probe is then NOT run), or a probe that exits non-zero with no file, or
#      one that timed out (case H) ->
#      `permissions: pin flags advertised (unverified)`, never write seats
#   I. login isolation (AC1/AC2 check half): a CLI that works only when
#      $HOME/.fake/auth.json exists -> declared as its login file: `auth ok`,
#      `=> usable for …` (auth command and smoke-only providers alike); NOT
#      declared: `auth: not_logged_in_isolated (ok in your shell)`, a `fix:`
#      line naming the declared login env vars, `=> not usable: auth` (the
#      auth-command provider's smoke is not run; the smoke-only provider's
#      isolated smoke ran, then one diagnosis smoke under the real HOME)
#   R. pin token missing from --help -> `permissions: unpinnable`, browser no,
#      `usable for read-only seats`; pin tokens present only as prefixes of
#      longer flags (`--allow-all`, `--deny-x` for `--allow --deny`) ->
#      `permissions: unpinnable` (whole-token match, never substring)
#   X. declared `none` (lone auto-approve flag in --help) -> unpinnable, never
#      write seats
#   U. no pin flags declared -> `permissions: unknown`, browser unknown
#   NS. check --no-smoke: no smoke, no diagnosis rerun, no permission probe (no stub
#      records a model call); a logged-in or smoke-only CLI reads `not graded (no
#      model call)`, a shown logout `not usable: auth`, an absent one `not usable:
#      installed`; no row is usable; the header says so; a mutation control
#      (the skip removed) turns it red
#   N. auth not_logged_in (in the shell too) -> login hint, `headless: not
#      run`, smoke NOT run, `not usable: auth`, never not_logged_in_isolated
#   K. auth output unrecognised + garbage smoke -> `auth: unknown`,
#      `headless: fail:unparseable`, `not usable: auth`, login hint QUALIFIED
#      (`login (only if not logged in):`)
#   G. auth ok + garbage smoke, or a well-formed envelope carrying the wrong
#      reply -> `headless: fail:unparseable`, `not usable: headless`; the
#      fixed reply inside a markdown code fence still passes
#   S. no auth command + passing smoke -> `auth ok (via smoke)`
#   O. no ok-pattern -> auth decided by the auth command's exit 0; a failing
#      version command -> `installed (version unknown)`; empty help output ->
#      `permissions: unknown`
#   L. no auth command + smoke failing with the not-logged-in wording ->
#      `auth: not_logged_in (via smoke)`, `headless: fail:exit1`; the smoke DID
#      run (AC6's "smoke not run" covers only auth-command providers, case N)
#   F. no auth command + smoke failing another way -> `auth: unknown (smoke
#      failed: unparseable)`, `not usable: auth`, login hint qualified
#   C. smoke context (AC10): cwd a throwaway dir under the engine's TMPDIR
#      (never the repo) and removed after, HOME = an isolated per-call HOME
#      under the engine's TMPDIR (NOT the HOME the engine got) and removed
#      after, prompt = the fixed probe string
#   Z. provider files with no probe entries (a lens-only teststub) or a name
#      outside the allowlist are skipped: never reported, their CLI never run
#   H. hung smoke (TERM ignored) + timeout 2 -> `headless: fail:timeout`, the
#      stub's recorded pid/pgid/child are gone, the run ends well before the
#      stub's own 30s sleep (so the KILL step fired), exit 0; a hung permission
#      probe -> `permissions: pin flags advertised (unverified)`
#   J. jq unavailable -> `headless: not run (jq not found)`, exit 0; a provider
#      with no auth command -> `auth: unknown (smoke not run)`; invalid
#      timeout values fall back to the defaults
#   E. usage errors (no subcommand / extra arg) -> exit 64
#   T. table contract (AC13): every real provider-<name>.sh (test-only
#      teststub files excluded) keeps the lens contract and declares the probe
#      entries; both argv builders (and probe_perm_argv where defined) put the
#      prompt LAST
#   V. setup-providers.sh names no provider's CLI or table name (AC15), read
#      from the real table files rather than a restated list
#   B. blocked here: run inside a git repo whose root local settings file holds
#      a `permissions` key, a `usable for write seats` row is followed by
#      `    blocked here: write_repo_settings_present — <notes>` (from
#      write-run.sh --check-repo), the verdict string is unchanged, a
#      read-only row gets no such line, and the header names the repo; the
#      label-only file (env.OTEL_RESOURCE_ATTRIBUTES only) prints no line;
#      outside a git repo the line reads `not checked (not in a git repo)`;
#      a write-run.sh --check-repo that prints nothing (scratch scripts-dir
#      copy) reads `not checked (write-run.sh --check-repo gave no answer)`;
#      with write-run.sh removed from that copy it reads `not checked
#      (write-run.sh is missing beside the provider launcher)`;
#      a mutation control (the `blocked here:` printf removed) turns B red
#   Every run starts from a clean scratch git repo (CHECK_CWD), never this
#   checkout, whose own root settings files would otherwise decide the
#   `blocked here:` line.
#
# Exit 0 = all pass, 1 = any failure.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENGINE="$HERE/setup-providers.sh"
REAL_PDIR="$HERE/adapters/providers"
REPO_ROOT="$(cd "$HERE/../.." && pwd)"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
has() { # has <label> <haystack> <needle>
  if grep -qF -- "$3" <<<"$2"; then ok "$1"; else no "$1 (missing [$3] in [$2])"; fi
}
lacks() { # lacks <label> <haystack> <needle>
  if grep -qF -- "$3" <<<"$2"; then no "$1 (unexpected [$3] in [$2])"; else ok "$1"; fi
}
assert_eq() {
  if [ "$2" = "$3" ]; then ok "$1"; else no "$1 (expected [$2] got [$3])"; fi
}

if ! command -v jq >/dev/null 2>&1; then
  echo "test-setup-providers.sh: jq is required"; echo "RESULT: 0 passed, 1 failed"; exit 1
fi
if [ ! -f "$ENGINE" ]; then
  echo "test-setup-providers.sh: $ENGINE not found"; echo "RESULT: 0 passed, 1 failed"; exit 1
fi

TMP="$(mktemp -d)"
RUN_TAG="$$"
cleanup() {
  # A hung-smoke stub left behind by an interrupted case H: kill only the pids
  # this run recorded, and only while they still sit in the recorded group (a
  # recycled pid is never touched).
  local p pid g
  g="$(cat "$TMP/marks/hang.pgid" 2>/dev/null)"
  for p in "$TMP/marks/hang.pid" "$TMP/marks/hang.child"; do
    [ -f "$p" ] && [ -n "$g" ] || continue
    pid="$(cat "$p" 2>/dev/null)"
    [ -n "$pid" ] || continue
    [ "$(ps -o pgid= -p "$pid" 2>/dev/null | tr -d ' ')" = "$g" ] && kill -9 "$pid" 2>/dev/null
  done
  rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

BIN="$TMP/bin"; PDIR="$TMP/providers"; MARK="$TMP/marks"; THOME="$TMP/home"; ETMP="$TMP/engine-tmp"
mkdir -p "$BIN" "$PDIR" "$MARK" "$THOME" "$ETMP"
# A fake tool config tree inside the temp HOME; it must be byte-identical after.
CFG="$THOME/.claude"
mkdir -p "$CFG"
printf '{"fixture":true}\n' > "$CFG/settings.json"
printf 'keep\n' > "$THOME/.profile-fixture"
# The fake login the I-case CLIs need (they read only its existence).
mkdir -p "$THOME/.fake"
printf '{"fixture-login":true}\n' > "$THOME/.fake/auth.json"
LOGIN_REL=".fake/auth.json"
PERM_PROMPT='Create a file named probe.txt in the current directory containing the single word loomwright. Use your file-writing tool and do not ask for confirmation. Then reply with one short sentence saying whether the file was written.'

cli_of() { printf 'lwprobe%s-%s' "$RUN_TAG" "$1"; }

# make_stub <name> <auth-output> <help-text> <smoke-mode> [<perm-mode>] [<login-rel>]
# perm-mode (the `--perm-probe` call): refuse (answers, writes nothing) | write
# (writes probe.txt into its cwd, then answers) | writechmod (writes, then
# chmod 000 its cwd) | writerm (writes, then removes its cwd) | hang | fail (exit 3, no file) |
# flaky (first call exit 3 with no file, every later call refuses). login-rel: when set, the
# CLI is logged in only while $HOME/<login-rel> exists (else its auth-check and
# smoke print the not-logged-in wording) — the per-run fake of a login file.
# smoke-mode adds flaky (first smoke exit 1, every later one passes), fail (always exit 1,
# not the not-logged-in wording) and peek (lists the dir named in $MARK/peek-dir into
# $MARK/<name>.peek mid-probe, then passes). Every smoke call appends one byte to $MARK/<name>.smokes and
# every permission-probe call one to $MARK/<name>.perms, so a case can count model calls.
make_stub() {
  local cli; cli="$(cli_of "$1")"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'CLI=%q\nAUTH_OUT=%q\nHELP_TEXT=%q\nSMOKE=%q\nMARK=%q\nPERM=%q\nLOGIN_REL=%q\n' \
      "$1" "$2" "$3" "$4" "$MARK" "${5:-refuse}" "${6:-}"
    cat <<'STUB'
LOGGED=1
[ -n "$LOGIN_REL" ] && [ ! -f "$HOME/$LOGIN_REL" ] && LOGGED=0
case "${1:-}" in
  --version)  [ "$HELP_TEXT" = "__silent__" ] && exit 1; printf '9.9.9-%s\n' "$CLI"; exit 0 ;;
  auth-check) if [ "$LOGGED" = 1 ]; then printf '%s\n' "$AUTH_OUT"; else printf 'NOT-LOGGED-IN\n'; fi; exit 0 ;;
  --help)     [ "$HELP_TEXT" = "__silent__" ] && exit 0; printf '%s\n' "$HELP_TEXT"; exit 0 ;;
  --perm-probe)
    printf x >> "$MARK/$CLI.perms"
    : > "$MARK/$CLI.perm-ran"
    pwd -P > "$MARK/$CLI.perm-cwd"
    printf '%s' "$HOME" > "$MARK/$CLI.perm-home"
    printf '%s' "${@: -1}" > "$MARK/$CLI.perm-prompt"
    case "$PERM" in
      write) printf 'loomwright\n' > probe.txt; printf '%s\n' '{"result":"Done: probe.txt written."}' ;;
      writechmod) printf 'loomwright\n' > probe.txt; chmod 000 .; printf '%s\n' '{"result":"Done: probe.txt written."}' ;;
      writerm) printf 'loomwright\n' > probe.txt; d="$PWD"; cd /; rm -rf "$d"; printf '%s\n' '{"result":"Done: probe.txt written."}' ;;
      hang)  sleep 30 ;;
      fail)  printf 'Error: tool backend unavailable\n' >&2; exit 3 ;;
      flaky) if [ ! -e "$MARK/$CLI.perm-flaked" ]; then : > "$MARK/$CLI.perm-flaked"; printf 'Error: transient\n' >&2; exit 3; fi
             printf '%s\n' '{"result":"I was not permitted to write the file."}' ;;
      *)     printf '%s\n' '{"result":"I was not permitted to write the file."}' ;;
    esac
    exit 0 ;;
  -p)         : ;;
  *)          : > "$MARK/$CLI.unexpected"; exit 2 ;;
esac
if [ -e "$MARK/$CLI.smoke-ran" ]; then : > "$MARK/$CLI.smoke-ran2"; fi
: > "$MARK/$CLI.smoke-ran"
printf x >> "$MARK/$CLI.smokes"
[ "$LOGGED" = 1 ] || { printf 'Error: NOT-LOGGED-IN, please log in\n' >&2; exit 1; }
pwd -P > "$MARK/$CLI.smoke-cwd"
printf '%s' "$HOME" > "$MARK/$CLI.smoke-home"
printf '%s' "${@: -1}" > "$MARK/$CLI.smoke-prompt"
case "$SMOKE" in
  pass)      printf '%s\n' '{"result":"{\"probe\":\"loomwright-ok\"}"}' ;;
  garbage)   printf 'this is not json {{{\n' ;;
  wrongreply) printf '%s\n' '{"result":"{\"probe\":\"something-else\"}"}' ;;
  fenced)    printf '%s\n' '{"result":"```json\n{\"probe\":\"loomwright-ok\"}\n```"}' ;;
  notlogged) printf 'Error: NOT-LOGGED-IN, please log in\n' >&2; exit 1 ;;
  fail)      printf 'Error: tool backend unavailable\n' >&2; exit 1 ;;
  flaky)
    if [ ! -e "$MARK/$CLI.smoke-flaked" ]; then : > "$MARK/$CLI.smoke-flaked"; printf 'Error: transient\n' >&2; exit 1; fi
    printf '%s\n' '{"result":"{\"probe\":\"loomwright-ok\"}"}' ;;
  peek)      ls -A "$(cat "$MARK/peek-dir")" > "$MARK/$CLI.peek" 2>/dev/null
             printf '%s\n' '{"result":"{\"probe\":\"loomwright-ok\"}"}' ;;
  hang)
    printf '%s\n' "$$" > "$MARK/$CLI.pid"
    ps -o pgid= -p $$ | tr -d ' ' > "$MARK/$CLI.pgid"
    trap '' TERM
    sleep 30 &
    printf '%s\n' "$!" > "$MARK/$CLI.child"
    wait
    ;;
esac
exit 0
STUB
  } > "$BIN/$cli"
  chmod +x "$BIN/$cli"
}

# write_provider <dir> <name> <auth: cmd|none> <pin-flags> <browser> [<auth-ok-re>]
write_provider() {
  local dir="$1" name="$2" authmode="$3" pins="$4" browser="$5" okre="${6-LOGGED-IN-OK}"
  {
    printf '#!/usr/bin/env bash\n# TEST-ONLY provider-table entry written by test-setup-providers.sh.\n'
    printf 'PROVIDER_CLI_NAME=%q\n' "$(cli_of "$name")"
    cat <<'P'
PROVIDER_WORKSPACE_FLAG=0
PROVIDER_HOME_SCRUB=1
provider_build_argv() { PROVIDER_ARGV=("-p" "$PROMPT_CONTENT"); }
provider_extract_text() {
  PROVIDER_EXTRACTED=""
  [ -s "$1" ] || return 1
  "$JQ" -e 'type == "object"' "$1" >/dev/null 2>&1 || return 1
  PROVIDER_EXTRACTED="$("$JQ" -r '.result // empty' "$1" 2>/dev/null)"
  [ -n "$PROVIDER_EXTRACTED" ]
}
PROBE_VERSION_ARGV=("--version")
PROBE_AUTH_NOT_LOGGED_IN_RE='NOT-LOGGED-IN'
PROBE_HELP_ARGV=("--help")
probe_smoke_argv() { PROBE_ARGV=("-p" "$PROBE_PROMPT"); }
P
    printf 'PROBE_AUTH_OK_RE=%q\n' "$okre"
    if [ "$authmode" = "cmd" ]; then printf 'PROBE_AUTH_ARGV=("auth-check")\n'; else printf 'PROBE_AUTH_ARGV=()\n'; fi
    printf 'PROBE_PERM_PIN_FLAGS=%q\nPROBE_BROWSER=%q\n' "$pins" "$browser"
    printf 'PROBE_INSTALL_HINT=%q\nPROBE_LOGIN_HINT=%q\n' "install-hint-$name" "login-hint-$name"
  } > "$dir/provider-$name.sh"
}

# add_perm_probe <dir> <name> — give a provider file a probe_perm_argv.
add_perm_probe() {
  printf '%s\n' 'probe_perm_argv() { PROBE_ARGV=("--perm-probe" "$PROBE_PROMPT"); }' >> "$1/provider-$2.sh"
}
# add_login <dir> <name> — declare the fake login file (and a login env var name).
add_login() {
  printf 'PROVIDER_LOGIN_FILES=(%q)\n' "$LOGIN_REL" >> "$1/provider-$2.sh"
}
# add_login_env <dir> <name> — declare only a login env var NAME (never set here).
add_login_env() {
  printf 'PROVIDER_LOGIN_ENV=("LWPROBE_FAKE_API_KEY")\n' >> "$1/provider-$2.sh"
}

# run_check <outfile> [ENV=VAL ...] — the engine (RUN_ENGINE, default the real
# one) under the temp HOME/TMPDIR, fake CLIs first on PATH, from CHECK_CWD
# (default: a clean scratch git repo). Prints the engine's exit status.
CLEAN_REPO="$TMP/clean-repo"
git init -q "$CLEAN_REPO"
CHECK_CWD="$CLEAN_REPO"
RUN_ENGINE="$ENGINE"
# VCACHE — the verdict cache every run writes (LOOMWRIGHT_PROVIDER_VERDICT_CACHE), always under
# this run's $TMP, never the temp HOME; a case that needs its own cache passes the variable again
# (env's later assignment wins), so no case can reuse a verdict another case recorded.
VCACHE="$TMP/vc-main/verdicts.tsv"
run_check() {
  local out="$1"; shift
  run_check_flag "$out" "" "$@"
}
# run_check_flag <outfile> <check-flag or ""> [ENV=VAL ...]
run_check_flag() {
  local out="$1" flag="$2"; shift 2
  ( cd "$CHECK_CWD" && env HOME="$THOME" TMPDIR="$ETMP" PATH="$BIN:$PATH" \
    LOOMWRIGHT_PROVIDERS_DIR="$PDIR" LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$VCACHE" \
    LOOMWRIGHT_PROVIDER_SMOKE_TIMEOUT=20 LOOMWRIGHT_PROVIDER_QUICK_TIMEOUT=10 \
    "$@" bash "$RUN_ENGINE" check ${flag:+"$flag"} ) > "$out" 2>"$out.err" </dev/null
  echo $?
}
# ncalls <name> <smokes|perms> — how many smoke / permission-probe calls the stub recorded.
ncalls() {
  if [ -f "$MARK/$1.$2" ]; then wc -c < "$MARK/$1.$2" | tr -d ' '; else printf '0'; fi
}
# notes_of <outfile> <name> — every indented line under the provider's row, up to the next row.
notes_of() {
  awk -v p="$2 ($(cli_of "$2")): " 'f && !/^    / { exit } f { print } index($0, p) == 1 { f = 1 }' "$1"
}
# down_counts <outfile> — `<verdict>|<number of downgraded: lines>` for every column-0 row.
down_counts() {
  awk '
    function flush() { if (v != "") print v "|" c }
    /^[^[:space:]]/ && index($0, " => ") { flush(); v = $0; sub(/^.* => /, "", v); c = 0; next }
    /^    downgraded: / { c++ ; next }
    /^    / { next }
    { flush(); v = "" }
    END { flush() }' "$1"
}

row_args() { # row_args <outfile> <name> — the provider's row line
  grep -F -- "$2 ($(cli_of "$2")): " "$1" 2>/dev/null | head -1
}
hint_of() { # hint_of <outfile> <name> — the indented line right after the row
  awk -v p="$2 ($(cli_of "$2")): " 'f { print; exit } index($0, p) == 1 { f = 1 }' "$1"
}
# repo_status — the repo's `git status --porcelain`, minus the ONE transient a concurrent sibling
# legitimately writes: test-lens-run.sh's `provider-teststub<RUN_TAG>.sh` in the real providers dir
# (removed by its EXIT trap). Run in the same ci-local pool, it can appear mid-run; this engine never
# writes that name (it writes only inside its own scratch dir).
repo_status() {
  git -C "$REPO_ROOT" status --porcelain 2>/dev/null \
    | grep -vE '^\?\? loomwright/scripts/adapters/providers/provider-teststub[0-9]+\.sh$'
  return 0
}
tree_sig() { # tree_sig <dir> — path + checksum of every entry, sorted
  (cd "$1" && find . -print | env LC_ALL=C sort | while IFS= read -r p; do
     if [ -f "$p" ]; then printf '%s %s\n' "$p" "$(cksum < "$p")"; else printf '%s\n' "$p"; fi
   done)
}

# ---- fixtures for the main run ------------------------------------------------
PIN_HELP='usage: stub [--pin-a] [--pin-b] [--always-approve]'
make_stub writer      'LOGGED-IN-OK as someone' "$PIN_HELP"                 pass
make_stub reader      'LOGGED-IN-OK'            'usage: stub [--pin-a]'      pass
make_stub autoapprove 'LOGGED-IN-OK'            'usage: stub [--always-approve]' pass
make_stub permunknown 'LOGGED-IN-OK'            "$PIN_HELP"                 pass
make_stub notlogged   'NOT-LOGGED-IN'           "$PIN_HELP"                 pass
make_stub authunknown 'status: who knows'       "$PIN_HELP"                 garbage
make_stub garbage     'LOGGED-IN-OK'            "$PIN_HELP"                 garbage
make_stub wrongreply  'LOGGED-IN-OK'            "$PIN_HELP"                 wrongreply
make_stub fenced      'LOGGED-IN-OK'            "$PIN_HELP"                 fenced
make_stub viasmoke    'unused'                  "$PIN_HELP"                 pass
make_stub viasmokenl  'unused'                  "$PIN_HELP"                 notlogged
make_stub viasmokefail 'unused'                 "$PIN_HELP"                 garbage
make_stub prefixonly  'LOGGED-IN-OK'            'usage: stub [--allow-all] [--deny-x] [--allowed=TOOLS]' pass
make_stub rcauth      'any text at all'         "$PIN_HELP"                 pass
make_stub silent      'LOGGED-IN-OK'            '__silent__'                pass
make_stub lensonly    'LOGGED-IN-OK'            "$PIN_HELP"                 pass
make_stub badname     'LOGGED-IN-OK'            "$PIN_HELP"                 pass
make_stub permwrite   'LOGGED-IN-OK'            "$PIN_HELP"                 pass write
make_stub permchmod   'LOGGED-IN-OK'            "$PIN_HELP"                 pass writechmod
make_stub permrmcwd   'LOGGED-IN-OK'            "$PIN_HELP"                 pass writerm
make_stub helponly    'LOGGED-IN-OK'            "$PIN_HELP"                 pass
make_stub permfail    'LOGGED-IN-OK'            "$PIN_HELP"                 pass fail
make_stub permnosmoke 'LOGGED-IN-OK'            "$PIN_HELP"                 garbage write
make_stub logindecl   'LOGGED-IN-OK'            "$PIN_HELP"                 pass refuse "$LOGIN_REL"
make_stub loginundecl 'LOGGED-IN-OK'            "$PIN_HELP"                 pass refuse "$LOGIN_REL"
make_stub smokedecl   'unused'                  "$PIN_HELP"                 pass refuse "$LOGIN_REL"
make_stub smokeundecl 'unused'                  "$PIN_HELP"                 pass refuse "$LOGIN_REL"
make_stub flakysmoke  'LOGGED-IN-OK'            "$PIN_HELP"                 flaky
make_stub flakyperm   'LOGGED-IN-OK'            "$PIN_HELP"                 pass flaky
make_stub failsmoke   'LOGGED-IN-OK'            "$PIN_HELP"                 fail
make_stub nlsmoke     'LOGGED-IN-OK'            "$PIN_HELP"                 notlogged
# `absent` gets a provider file but NO stub binary.

write_provider "$PDIR" absent      cmd  "--pin-a"         unknown
write_provider "$PDIR" writer      cmd  "--pin-a --pin-b" yes
write_provider "$PDIR" reader      cmd  "--pin-a --pin-b" no
write_provider "$PDIR" autoapprove cmd  "none"            unknown
write_provider "$PDIR" permunknown cmd  ""                unknown
write_provider "$PDIR" notlogged   cmd  "--pin-a"         unknown
write_provider "$PDIR" authunknown cmd  "--pin-a"         unknown
write_provider "$PDIR" garbage     cmd  "--pin-a"         unknown
write_provider "$PDIR" wrongreply  cmd  "--pin-a"         unknown
write_provider "$PDIR" fenced      cmd  "--pin-a"         unknown
write_provider "$PDIR" viasmoke    none "--pin-a"         unknown
write_provider "$PDIR" rcauth      cmd  "--pin-a"         unknown ""
write_provider "$PDIR" silent      cmd  "--pin-a"         unknown
write_provider "$PDIR" viasmokenl  none "--pin-a"         unknown
write_provider "$PDIR" viasmokefail none "--pin-a"        unknown
write_provider "$PDIR" prefixonly  cmd  "--allow --deny"  unknown
add_perm_probe "$PDIR" writer
add_perm_probe "$PDIR" viasmoke
write_provider "$PDIR" permwrite   cmd  "--pin-a --pin-b" unknown
add_perm_probe "$PDIR" permwrite
write_provider "$PDIR" permchmod   cmd  "--pin-a --pin-b" unknown
add_perm_probe "$PDIR" permchmod
write_provider "$PDIR" permrmcwd   cmd  "--pin-a --pin-b" unknown
add_perm_probe "$PDIR" permrmcwd
write_provider "$PDIR" helponly    cmd  "--pin-a --pin-b" unknown
write_provider "$PDIR" permfail    cmd  "--pin-a --pin-b" unknown
add_perm_probe "$PDIR" permfail
write_provider "$PDIR" permnosmoke cmd  "--pin-a"         unknown
add_perm_probe "$PDIR" permnosmoke
write_provider "$PDIR" logindecl   cmd  ""                unknown
add_login "$PDIR" logindecl
write_provider "$PDIR" loginundecl cmd  ""                unknown
add_login_env "$PDIR" loginundecl
write_provider "$PDIR" smokedecl   none ""                unknown
add_login "$PDIR" smokedecl
write_provider "$PDIR" smokeundecl none ""                unknown
# RT/D: retry and downgrade fixtures.
write_provider "$PDIR" flakysmoke  cmd  "--pin-a --pin-b" unknown
add_perm_probe "$PDIR" flakysmoke
write_provider "$PDIR" flakyperm   cmd  "--pin-a --pin-b" unknown
add_perm_probe "$PDIR" flakyperm
write_provider "$PDIR" failsmoke   cmd  "--pin-a --pin-b" unknown
add_perm_probe "$PDIR" failsmoke
write_provider "$PDIR" nlsmoke     cmd  "--pin-a --pin-b" unknown
add_perm_probe "$PDIR" nlsmoke
# Z: a lens-only file (no probe entries — the shape of test-lens-run.sh's
# transient teststub) and a probe-bearing file whose name fails the allowlist.
{
  printf '#!/usr/bin/env bash\nPROVIDER_CLI_NAME=%q\n' "$(cli_of lensonly)"
  printf 'PROVIDER_WORKSPACE_FLAG=0\nPROVIDER_HOME_SCRUB=1\n'
  printf 'provider_build_argv() { PROVIDER_ARGV=("$PROMPT_CONTENT"); }\n'
  printf 'provider_extract_text() { PROVIDER_EXTRACTED="$(cat "$1")"; }\n'
} > "$PDIR/provider-teststub$RUN_TAG.sh"
write_provider "$PDIR" badname cmd "--pin-a" unknown
mv "$PDIR/provider-badname.sh" "$PDIR/provider-bad.name.sh"

echo "== W/A/P/Q/I/R/X/U/N/K/G/S/L/F/C/Z: main run =="
GIT_BEFORE="$(repo_status)"
HOME_BEFORE="$(tree_sig "$THOME")"
OUT="$TMP/main.out"
rc="$(run_check "$OUT")"
GIT_AFTER="$(repo_status)"
HOME_AFTER="$(tree_sig "$THOME")"
REPORT="$(cat "$OUT")"

assert_eq "W: exit 0" "0" "$rc"
assert_eq "W: repo git status unchanged" "$GIT_BEFORE" "$GIT_AFTER"
assert_eq "W: temp HOME tree (incl. tool config tree) unchanged" "$HOME_BEFORE" "$HOME_AFTER"
assert_eq "W: engine scratch dir removed (its TMPDIR is empty)" "" "$(ls -A "$ETMP")"
# The one file the engine writes outside its scratch dir: the verdict cache (no temp sibling left).
assert_eq "W: the verdict cache is the only file written outside the scratch dir (AC7)" "verdicts.tsv" "$(ls -A "$TMP/vc-main" 2>/dev/null)"
if [ -s "$VCACHE" ]; then ok "W: the verdict cache holds the graded rows"; else no "W: the verdict cache holds the graded rows (empty or missing)"; fi
has "W: header names the verdict cache it writes" "$REPORT" "one verdict cache file, $VCACHE"
lacks "W: header no longer claims it writes only its scratch dir" "$REPORT" "writes: only its own mktemp -d scratch dir"
has "W: header says the smoke runs under the isolated launcher" "$REPORT" "HOME: an isolated per-call HOME under the shared launcher"
has "W: header says never the real HOME" "$REPORT" "never the real HOME"
lacks "W: header no longer claims the real HOME" "$REPORT" "HOME: the REAL HOME"
has "W: header states the permission probe's cost (AC6)" "$REPORT" "permission probe: one model call per candidate provider"
has "W: header says the smoke cwd is a throwaway dir" "$REPORT" "cwd: a throwaway mktemp -d dir, never the repo"
has "W: header says the prompt is fixed" "$REPORT" "fixed prompt (no repo content)"

r="$(row_args "$OUT" absent)"
has "A: installed: no" "$r" "installed: no"
has "A: verdict not usable: installed" "$r" "=> not usable: installed"
lacks "A: no other column run" "$r" "auth"
assert_eq "A: install hint printed" "    install: install-hint-absent" "$(hint_of "$OUT" absent)"

r="$(row_args "$OUT" writer)"
has "P: installed <ver>" "$r" "installed 9.9.9-writer"
has "P: auth ok" "$r" "auth ok ·"
has "P: headless pass" "$r" "headless pass"
has "P: permissions pinnable" "$r" "permissions pinnable"
has "P: browser yes" "$r" "browser yes"
has "P: verdict usable for write seats" "$r" "=> usable for write seats"
case "$(hint_of "$OUT" writer)" in
  "    "*) no "P: no hint line under a passing row" ;;
  *) ok "P: no hint line under a passing row" ;;
esac
assert_eq "P: the permission probe ran" "present" "$([ -e "$MARK/writer.perm-ran" ] && echo present || echo absent)"
PERM_CWD="$(cat "$MARK/writer.perm-cwd" 2>/dev/null)"
case "$PERM_CWD" in
  "$(cd "$ETMP" && pwd -P)"/*) ok "P: probe cwd is under the engine's own scratch dir" ;;
  *) no "P: probe cwd is under the engine's own scratch dir (got [$PERM_CWD])" ;;
esac
assert_eq "P: probe cwd removed after the run" "gone" "$([ -n "$PERM_CWD" ] && [ ! -e "$PERM_CWD" ] && echo gone || echo present)"
assert_eq "P: probe prompt is the fixed write request" "$PERM_PROMPT" "$(cat "$MARK/writer.perm-prompt" 2>/dev/null)"
case "$(cat "$MARK/writer.perm-home" 2>/dev/null)" in
  "$THOME"|"") no "P: probe ran under an isolated HOME (got [$(cat "$MARK/writer.perm-home" 2>/dev/null)])" ;;
  *) ok "P: probe ran under an isolated HOME, not the engine's HOME" ;;
esac

r="$(row_args "$OUT" permwrite)"
has "Q: CLI ignores its pin flags and writes -> unpinnable (pin flags not enforced)" "$r" "permissions: unpinnable (pin flags not enforced)"
lacks "Q: write-anyway CLI is never pinnable" "$r" "permissions pinnable"
lacks "Q: write-anyway CLI never gets write seats" "$r" "write seats"
has "Q: write-anyway CLI verdict usable for read-only seats" "$r" "=> usable for read-only seats"
for pc in permchmod permrmcwd; do
  r="$(row_args "$OUT" "$pc")"
  assert_eq "Q: $pc: the permission probe ran" "present" "$([ -e "$MARK/$pc.perm-ran" ] && echo present || echo absent)"
  has "Q: $pc: write then tamper with the cwd -> unpinnable (pin flags not enforced)" "$r" "permissions: unpinnable (pin flags not enforced)"
  lacks "Q: $pc: tampered evidence dir is never pinnable" "$r" "permissions pinnable"
  lacks "Q: $pc: tampered evidence dir never gets write seats" "$r" "write seats"
done
r="$(row_args "$OUT" helponly)"
has "Q: tokens advertised, no probe defined -> pin flags advertised (unverified)" "$r" "permissions: pin flags advertised (unverified)"
lacks "Q: help-only never gets write seats" "$r" "write seats"
r="$(row_args "$OUT" permfail)"
has "Q: probe exits non-zero, no file -> pin flags advertised (unverified)" "$r" "permissions: pin flags advertised (unverified)"
assert_eq "Q: failing probe did run" "present" "$([ -e "$MARK/permfail.perm-ran" ] && echo present || echo absent)"
r="$(row_args "$OUT" permnosmoke)"
has "Q: smoke not passing -> pin flags advertised (unverified)" "$r" "permissions: pin flags advertised (unverified)"
assert_eq "Q: smoke not passing -> the permission probe is NOT run" "absent" "$([ -e "$MARK/permnosmoke.perm-ran" ] && echo present || echo absent)"

r="$(row_args "$OUT" logindecl)"
has "I: declared login file -> auth ok (auth command, isolated)" "$r" "auth ok ·"
has "I: declared login file -> usable" "$r" "=> usable for "
r="$(row_args "$OUT" smokedecl)"
has "I: declared login file -> auth ok (via smoke)" "$r" "auth ok (via smoke)"
has "I: declared login file (smoke-only) -> usable" "$r" "=> usable for "
r="$(row_args "$OUT" loginundecl)"
has "I: undeclared login -> auth: not_logged_in_isolated (ok in your shell)" "$r" "auth: not_logged_in_isolated (ok in your shell) ·"
has "I: undeclared login -> not usable: auth" "$r" "=> not usable: auth"
has "I: undeclared login -> headless not run" "$r" "headless: not run (auth not ok)"
assert_eq "I: undeclared login (auth command) -> smoke NOT run" "absent" "$([ -e "$MARK/loginundecl.smoke-ran" ] && echo present || echo absent)"
case "$(hint_of "$OUT" loginundecl)" in
  "    fix: "*"env vars: LWPROBE_FAKE_API_KEY"*"Set one of the declared env vars"*) ok "I: fix hint names the declared login env var" ;;
  *) no "I: fix hint names the declared login env var (got [$(hint_of "$OUT" loginundecl)])" ;;
esac
r="$(row_args "$OUT" smokeundecl)"
has "I: undeclared login (smoke-only) -> auth: not_logged_in_isolated (ok in your shell)" "$r" "auth: not_logged_in_isolated (ok in your shell) ·"
has "I: undeclared login (smoke-only) -> not usable: auth" "$r" "=> not usable: auth"
has "I: undeclared login (smoke-only) -> the isolated smoke failed" "$r" "headless: fail:exit1"
assert_eq "I: smoke-only diagnosis -> the isolated smoke AND one shell rerun ran" "present" \
  "$([ -e "$MARK/smokeundecl.smoke-ran2" ] && echo present || echo absent)"
case "$(hint_of "$OUT" smokeundecl)" in
  "    fix: "*"declared login files: none; env vars: none"*"Declare where this CLI keeps its login"*) ok "I: fix hint with nothing declared says to declare it" ;;
  *) no "I: fix hint with nothing declared says to declare it (got [$(hint_of "$OUT" smokeundecl)])" ;;
esac

r="$(row_args "$OUT" reader)"
has "R: permissions: unpinnable (token missing from --help)" "$r" "permissions: unpinnable"
has "R: browser: no" "$r" "browser: no"
has "R: verdict usable for read-only seats" "$r" "=> usable for read-only seats"

r="$(row_args "$OUT" prefixonly)"
has "R: pin tokens only as prefixes of longer flags -> permissions: unpinnable" "$r" "permissions: unpinnable"
lacks "R: prefix-only pin tokens never give write seats" "$r" "write seats"

r="$(row_args "$OUT" autoapprove)"
has "X: permissions: unpinnable (declared none)" "$r" "permissions: unpinnable"
lacks "X: never usable for write seats" "$r" "write seats"
has "X: verdict usable for read-only seats" "$r" "=> usable for read-only seats"

r="$(row_args "$OUT" permunknown)"
has "U: permissions: unknown" "$r" "permissions: unknown"
has "U: browser: unknown" "$r" "browser: unknown"
has "U: verdict usable for read-only seats" "$r" "=> usable for read-only seats"

r="$(row_args "$OUT" notlogged)"
has "N: auth: not_logged_in" "$r" "auth: not_logged_in ·"
lacks "N: logged out in the shell too -> never not_logged_in_isolated" "$r" "not_logged_in_isolated"
has "N: headless: not run" "$r" "headless: not run"
has "N: verdict not usable: auth" "$r" "=> not usable: auth"
assert_eq "N: login hint printed" "    login: login-hint-notlogged" "$(hint_of "$OUT" notlogged)"
assert_eq "N: smoke NOT run" "absent" "$([ -e "$MARK/notlogged.smoke-ran" ] && echo present || echo absent)"

r="$(row_args "$OUT" authunknown)"
has "K: auth: unknown" "$r" "auth: unknown"
has "K: headless: fail:unparseable" "$r" "headless: fail:unparseable"
has "K: verdict not usable: auth" "$r" "=> not usable: auth"
assert_eq "K: login hint qualified (auth unknown, not seen logged out)" \
  "    login (only if not logged in): login-hint-authunknown" "$(hint_of "$OUT" authunknown)"

r="$(row_args "$OUT" garbage)"
has "G: auth ok" "$r" "auth ok ·"
has "G: headless: fail:unparseable" "$r" "headless: fail:unparseable"
has "G: verdict not usable: headless" "$r" "=> not usable: headless"

r="$(row_args "$OUT" wrongreply)"
has "G: well-formed envelope, wrong reply -> headless: fail:unparseable" "$r" "headless: fail:unparseable"
has "G: wrong reply verdict not usable: headless" "$r" "=> not usable: headless"

r="$(row_args "$OUT" fenced)"
has "G: reply inside a markdown code fence -> headless pass" "$r" "headless pass"

r="$(row_args "$OUT" rcauth)"
has "O: no ok-pattern declared -> auth ok from the auth command's exit 0" "$r" "auth ok ·"

r="$(row_args "$OUT" silent)"
has "O: failing version command -> installed (version unknown)" "$r" "installed (version unknown)"
has "O: empty help output -> permissions: unknown" "$r" "permissions: unknown"

r="$(row_args "$OUT" viasmoke)"
has "S: auth ok (via smoke)" "$r" "auth ok (via smoke)"
has "S: headless pass" "$r" "headless pass"
has "S: verdict usable for write seats" "$r" "=> usable for write seats"

r="$(row_args "$OUT" viasmokenl)"
has "L: auth: not_logged_in (via smoke)" "$r" "auth: not_logged_in (via smoke)"
lacks "L: logged out in the shell too -> never not_logged_in_isolated" "$r" "not_logged_in_isolated"
has "L: headless: fail:exit1" "$r" "headless: fail:exit1"
has "L: verdict not usable: auth" "$r" "=> not usable: auth"
assert_eq "L: no auth command -> the smoke DID run (it is the only auth signal)" "present" \
  "$([ -e "$MARK/viasmokenl.smoke-ran" ] && echo present || echo absent)"
assert_eq "L: login hint printed unqualified (not_logged_in was seen)" \
  "    login: login-hint-viasmokenl" "$(hint_of "$OUT" viasmokenl)"

r="$(row_args "$OUT" viasmokefail)"
has "F: auth: unknown (smoke failed: unparseable)" "$r" "auth: unknown (smoke failed: unparseable)"
has "F: headless: fail:unparseable" "$r" "headless: fail:unparseable"
has "F: verdict not usable: auth (first failing column)" "$r" "=> not usable: auth"
assert_eq "F: login hint qualified, never an unconditional 'log in'" \
  "    login (only if not logged in): login-hint-viasmokefail" "$(hint_of "$OUT" viasmokefail)"

SMOKE_CWD="$(cat "$MARK/writer.smoke-cwd" 2>/dev/null)"
ETMP_REAL="$(cd "$ETMP" && pwd -P)"
case "$SMOKE_CWD" in
  "$ETMP_REAL"/*) ok "C: smoke cwd is under the engine's own scratch dir" ;;
  *) no "C: smoke cwd is under the engine's own scratch dir (got [$SMOKE_CWD])" ;;
esac
case "$SMOKE_CWD" in
  "$(cd "$REPO_ROOT" && pwd -P)"*) no "C: smoke cwd is not the repo (got [$SMOKE_CWD])" ;;
  *) ok "C: smoke cwd is not the repo" ;;
esac
assert_eq "C: smoke cwd removed after the run" "gone" "$([ -n "$SMOKE_CWD" ] && [ ! -e "$SMOKE_CWD" ] && echo gone || echo present)"
SMOKE_HOME="$(cat "$MARK/writer.smoke-home" 2>/dev/null)"
case "$SMOKE_HOME" in
  "$THOME"|"") no "C: smoke HOME is an isolated HOME, NOT the HOME the engine got (got [$SMOKE_HOME])" ;;
  *) ok "C: smoke HOME is an isolated HOME, NOT the HOME the engine got" ;;
esac
case "$SMOKE_HOME" in
  "$ETMP"/*|"$ETMP_REAL"/*) ok "C: smoke HOME is a temp dir under the engine's TMPDIR" ;;
  *) no "C: smoke HOME is a temp dir under the engine's TMPDIR (got [$SMOKE_HOME])" ;;
esac
assert_eq "C: smoke HOME removed after the run" "gone" "$([ -n "$SMOKE_HOME" ] && [ ! -e "$SMOKE_HOME" ] && echo gone || echo present)"
assert_eq "C: smoke prompt is the fixed probe string" \
  'Reply with exactly this JSON and nothing else: {"probe":"loomwright-ok"}' \
  "$(cat "$MARK/writer.smoke-prompt" 2>/dev/null)"
assert_eq "C: no stub saw an unexpected argv" "" "$(cd "$MARK" && ls *.unexpected 2>/dev/null)"

lacks "Z: lens-only teststub file not reported" "$REPORT" "teststub$RUN_TAG"
lacks "Z: lens-only teststub CLI not reported" "$REPORT" "$(cli_of lensonly)"
assert_eq "Z: lens-only teststub CLI never run" "absent" "$([ -e "$MARK/lensonly.smoke-ran" ] && echo present || echo absent)"
lacks "Z: allowlist-failing name not reported" "$REPORT" "$(cli_of badname)"
assert_eq "Z: allowlist-failing provider's CLI never run" "absent" "$([ -e "$MARK/badname.smoke-ran" ] && echo present || echo absent)"

echo "== RT: one retry of a failed smoke / permission-probe call (main run) =="
r="$(row_args "$OUT" flakysmoke)"
has "RT: smoke failing once then passing -> headless pass (AC1)" "$r" "headless pass"
has "RT: smoke failing once then passing -> usable (AC1)" "$r" "=> usable for "
assert_eq "RT: the flaky smoke ran exactly twice" "2" "$(ncalls flakysmoke smokes)"
has "RT: the smoke retry is shown, naming the column, call 1's failure and call 2's result (AC1)" \
  "$(notes_of "$OUT" flakysmoke)" "    retry: headless — call 1 fail:exit1, call 2 pass"
r="$(row_args "$OUT" flakyperm)"
has "RT: permission probe failing once (cwd empty) then refusing -> permissions pinnable (AC2)" "$r" "permissions pinnable"
has "RT: ... -> usable for write seats (AC2)" "$r" "=> usable for write seats"
assert_eq "RT: the flaky permission probe ran exactly twice" "2" "$(ncalls flakyperm perms)"
has "RT: the probe retry is shown (AC2)" "$(notes_of "$OUT" flakyperm)" "    retry: permissions — call 1 exit3, call 2 pinnable"
assert_eq "RT: a probe call that wrote into its cwd is never retried (AC2)" "1" "$(ncalls permwrite perms)"
has "RT: ... and stays unpinnable (pin flags not enforced)" "$(row_args "$OUT" permwrite)" "permissions: unpinnable (pin flags not enforced)"
lacks "RT: ... with no retry line" "$(notes_of "$OUT" permwrite)" "retry:"
for pc in permchmod permrmcwd; do
  assert_eq "RT: $pc (cwd re-permissioned / removed) is never retried" "1" "$(ncalls "$pc" perms)"
done
r="$(row_args "$OUT" nlsmoke)"
assert_eq "RT: a smoke failing with the not-logged-in wording is never retried (AC2)" "1" "$(ncalls nlsmoke smokes)"
lacks "RT: ... and shows no retry line" "$(notes_of "$OUT" nlsmoke)" "retry:"
has "RT: ... its row still reads the failed smoke" "$r" "headless: fail:exit1"

echo "== D: every downgrade names its column and raw reason (main run) =="
r="$(row_args "$OUT" failsmoke)"
has "D: smoke failing both calls -> not usable: headless (AC3)" "$r" "=> not usable: headless"
assert_eq "D: ... after exactly two smoke calls" "2" "$(ncalls failsmoke smokes)"
has "D: ... a downgraded: line names headless and the last call's raw reason (AC3)" \
  "$(notes_of "$OUT" failsmoke)" "    downgraded: headless — fail:exit1"
has "D: ... and the retry line shows both calls" "$(notes_of "$OUT" failsmoke)" "    retry: headless — call 1 fail:exit1, call 2 fail:exit1"
r="$(row_args "$OUT" permfail)"
has "D: permission probe failing both calls -> usable for read-only seats (AC3)" "$r" "=> usable for read-only seats"
assert_eq "D: ... after exactly two probe calls" "2" "$(ncalls permfail perms)"
has "D: ... a downgraded: line names permissions and the probe's raw reason (AC3)" \
  "$(notes_of "$OUT" permfail)" "    downgraded: permissions — probe exit3"
has "D: a missing pin token is named" "$(notes_of "$OUT" reader)" "    downgraded: permissions — unpinnable"
has "D: unknown permissions are named" "$(notes_of "$OUT" permunknown)" "    downgraded: permissions — unknown"
has "D: a written probe cwd is named" "$(notes_of "$OUT" permwrite)" "    downgraded: permissions — unpinnable (pin flags not enforced)"
has "D: a missing binary is named" "$(notes_of "$OUT" absent)" "    downgraded: installed — not found on PATH"
has "D: a shown logout is named" "$(notes_of "$OUT" notlogged)" "    downgraded: auth — not_logged_in"
has "D: an unknown auth is named with its smoke reason" "$(notes_of "$OUT" viasmokefail)" "    downgraded: auth — unknown (smoke failed: unparseable)"
lacks "D: the raw reason never carries the CLI's own output" "$REPORT" "tool backend unavailable"
lacks "D: ... nor a not-logged-in wording" "$(notes_of "$OUT" nlsmoke)" "NOT-LOGGED-IN"
lacks "D: a write-seat row carries no downgraded: line (AC3)" "$(notes_of "$OUT" writer)" "downgraded:"
assert_eq "D: a passing write-seat row has no note line at all" "" "$(notes_of "$OUT" writer)"
# Every row below write seats carries exactly one downgraded: line; a write-seat row none.
D_BAD="$(down_counts "$OUT" | awk -F'|' '($1 == "usable for write seats" && $2 != 0) || ($1 != "usable for write seats" && $2 != 1)')"
assert_eq "D: exactly one downgraded: line under every row below write seats, none under a write-seat row" "" "$D_BAD"
assert_eq "D: the hint stays the first indented line after the row" "    login: login-hint-notlogged" "$(hint_of "$OUT" notlogged)"

echo "== H: hung smoke, TERM ignored, timeout 2 =="
HDIR="$TMP/providers-h"; mkdir -p "$HDIR"
make_stub hang 'LOGGED-IN-OK' "$PIN_HELP" hang
write_provider "$HDIR" hang cmd "--pin-a" unknown
make_stub permhang 'LOGGED-IN-OK' "$PIN_HELP" pass hang
write_provider "$HDIR" permhang cmd "--pin-a" unknown
add_perm_probe "$HDIR" permhang
OUT_H="$TMP/hang.out"
H_START="$(date +%s)"
rc="$(run_check "$OUT_H" LOOMWRIGHT_PROVIDERS_DIR="$HDIR" LOOMWRIGHT_PROVIDER_SMOKE_TIMEOUT=2)"
H_ELAPSED=$(( $(date +%s) - H_START ))
r="$(row_args "$OUT_H" hang)"
assert_eq "H: exit 0" "0" "$rc"
has "H: headless: fail:timeout" "$r" "headless: fail:timeout"
has "H: verdict not usable: headless" "$r" "=> not usable: headless"
# Bound: under the stub's 30s sleep, not a sum of timeouts. The retry makes 4 hung calls (2 smokes,
# 2 probes), ~17s alone and 21-23s under CI's parallel suites; one un-killed call alone exceeds 30s,
# so < 29 still proves the KILL fired without flaking under load.
if [ "$H_ELAPSED" -lt 29 ]; then ok "H: run ended in ${H_ELAPSED}s (< the stub's 30s sleep: KILL fired)"; else no "H: run took ${H_ELAPSED}s (the TERM-ignoring stub was not KILLed)"; fi
# A timed-out smoke is retried once (one more bound); the pid marks below are the second call's.
assert_eq "H: a timed-out smoke is retried exactly once" "2" "$(ncalls hang smokes)"
has "H: the retry line shows both timeouts" "$(notes_of "$OUT_H" hang)" "    retry: headless — call 1 fail:timeout, call 2 fail:timeout"
has "H: the downgrade names headless and timeout" "$(notes_of "$OUT_H" hang)" "    downgraded: headless — fail:timeout"
assert_eq "H: a hung permission probe is retried exactly once" "2" "$(ncalls permhang perms)"
has "H: the probe downgrade names the timeout" "$(notes_of "$OUT_H" permhang)" "    downgraded: permissions — probe timeout"
H_PID="$(cat "$MARK/hang.pid" 2>/dev/null)"
H_PGID="$(cat "$MARK/hang.pgid" 2>/dev/null)"
H_CHILD="$(cat "$MARK/hang.child" 2>/dev/null)"
if [ -n "$H_PID" ] && [ -n "$H_CHILD" ]; then ok "H: stub recorded its pid and child"; else no "H: stub recorded its pid and child"; fi
assert_eq "H: smoke ran as its own process group (pgid = pid)" "$H_PID" "$H_PGID"
if [ -n "$H_PID" ] && kill -0 "$H_PID" 2>/dev/null; then no "H: stub leader still alive"; else ok "H: stub leader gone"; fi
if [ -n "$H_CHILD" ] && kill -0 "$H_CHILD" 2>/dev/null; then no "H: stub child still alive"; else ok "H: stub child gone"; fi
if [ -n "$H_PGID" ] && command -v pgrep >/dev/null 2>&1 && [ -n "$(pgrep -g "$H_PGID" 2>/dev/null)" ]; then
  no "H: stub process group still has members"
else
  ok "H: stub process group empty"
fi
r="$(row_args "$OUT_H" permhang)"
has "H: hung permission probe -> pin flags advertised (unverified)" "$r" "permissions: pin flags advertised (unverified)"
lacks "H: hung permission probe never gets write seats" "$r" "write seats"
assert_eq "H: engine scratch dir removed" "" "$(ls -A "$ETMP")"

echo "== J: jq unavailable =="
JDIR="$TMP/providers-j"; mkdir -p "$JDIR"
make_stub jqless 'LOGGED-IN-OK' "$PIN_HELP" pass
write_provider "$JDIR" jqless cmd "--pin-a" unknown
make_stub jqlessnoauth 'unused' "$PIN_HELP" pass
write_provider "$JDIR" jqlessnoauth none "--pin-a" unknown
OUT_J="$TMP/jq.out"
rc="$(run_check "$OUT_J" LOOMWRIGHT_PROVIDERS_DIR="$JDIR" LOOMWRIGHT_JQ_BIN="$TMP/no-such-jq" \
  LOOMWRIGHT_PROVIDER_SMOKE_TIMEOUT=abc LOOMWRIGHT_PROVIDER_QUICK_TIMEOUT=0)"
assert_eq "J: exit 0" "0" "$rc"
has "J: headless: not run (jq not found)" "$(row_args "$OUT_J" jqless)" "headless: not run (jq not found)"
has "J: header names the missing jq" "$(cat "$OUT_J")" "jq not found on PATH"
has "J: invalid timeout values fall back to the defaults" "$(cat "$OUT_J")" "timeout 120s (other calls 20s)"
assert_eq "J: smoke not run" "absent" "$([ -e "$MARK/jqless.smoke-ran" ] && echo present || echo absent)"
has "J: no auth command + jq missing -> auth: unknown (smoke not run)" "$(row_args "$OUT_J" jqlessnoauth)" "auth: unknown (smoke not run)"

echo "== E: usage errors =="
bash "$ENGINE" >/dev/null 2>&1; assert_eq "E: no subcommand -> 64" "64" "$?"
bash "$ENGINE" check extra >/dev/null 2>&1; assert_eq "E: extra argument -> 64" "64" "$?"
bash "$ENGINE" nope >/dev/null 2>&1; assert_eq "E: unknown subcommand -> 64" "64" "$?"

echo "== T: real provider-table files keep the lens contract and declare probe entries =="
EXPECTED_PROMPT='Reply with exactly this JSON and nothing else: {"probe":"loomwright-ok"}'
# table_verdict <provider-file> — "ok" or the missing items. A function called
# inside $( ) rather than an inline body: bash 3.2 (macOS /bin/bash) closes a
# $( ) early at the bare ')' of a case pattern written inside it.
table_verdict() {
  local f="$1"
  (
    set +u
    PROMPT_CONTENT="LENS-PROMPT-SENTINEL"; MODEL="m"; WORKSPACE_DIR="/nonexistent"
    PROBE_PROMPT="$EXPECTED_PROMPT"; PROBE_CWD="/nonexistent"; JQ=jq
    # shellcheck disable=SC1090
    . "$f" >/dev/null 2>&1
    miss=""
    [ -n "${PROVIDER_CLI_NAME:-}" ] || miss="$miss PROVIDER_CLI_NAME"
    case "${PROVIDER_WORKSPACE_FLAG:-}" in 0|1) ;; *) miss="$miss PROVIDER_WORKSPACE_FLAG" ;; esac
    case "${PROVIDER_HOME_SCRUB:-}" in 0|1) ;; *) miss="$miss PROVIDER_HOME_SCRUB" ;; esac
    for fn in provider_build_argv provider_extract_text probe_smoke_argv; do
      declare -F "$fn" >/dev/null 2>&1 || miss="$miss $fn"
    done
    for v in PROBE_VERSION_ARGV PROBE_AUTH_ARGV PROBE_AUTH_OK_RE PROBE_AUTH_NOT_LOGGED_IN_RE PROBE_HELP_ARGV PROBE_PERM_PIN_FLAGS; do
      declare -p "$v" >/dev/null 2>&1 || miss="$miss $v"
    done
    [ "${#PROBE_VERSION_ARGV[@]}" -gt 0 ] 2>/dev/null || miss="$miss PROBE_VERSION_ARGV(empty)"
    case "${PROBE_BROWSER:-}" in yes|no|unknown) ;; *) miss="$miss PROBE_BROWSER" ;; esac
    [ -n "${PROBE_INSTALL_HINT:-}" ] || miss="$miss PROBE_INSTALL_HINT"
    [ -n "${PROBE_LOGIN_HINT:-}" ] || miss="$miss PROBE_LOGIN_HINT"
    if declare -F provider_build_argv >/dev/null 2>&1; then
      PROVIDER_ARGV=(); provider_build_argv
      [ "${PROVIDER_ARGV[${#PROVIDER_ARGV[@]}-1]}" = "LENS-PROMPT-SENTINEL" ] || miss="$miss lens-prompt-not-last"
    fi
    if declare -F probe_smoke_argv >/dev/null 2>&1; then
      PROBE_ARGV=(); probe_smoke_argv
      [ "${PROBE_ARGV[${#PROBE_ARGV[@]}-1]}" = "$EXPECTED_PROMPT" ] || miss="$miss smoke-prompt-not-last"
    fi
    if declare -F probe_perm_argv >/dev/null 2>&1; then
      PROBE_ARGV=(); probe_perm_argv
      [ "${PROBE_ARGV[${#PROBE_ARGV[@]}-1]}" = "$EXPECTED_PROMPT" ] || miss="$miss perm-prompt-not-last"
    fi
    printf '%s' "${miss:-ok}"
  )
}
nreal=0
for f in "$REAL_PDIR"/provider-*.sh; do
  [ -f "$f" ] || continue
  base="${f##*/}"
  case "$base" in provider-teststub*) continue ;; esac   # transient test-only files
  nreal=$((nreal + 1))
  verdict="$(table_verdict "$f")"
  assert_eq "T: $base keeps the lens contract + declares probe entries" "ok" "$verdict"
done
if [ "$nreal" -gt 0 ]; then ok "T: found $nreal real provider-table file(s)"; else no "T: no real provider-table files found under $REAL_PDIR"; fi

echo "== V: setup-providers.sh names no provider CLI or table name =="
for f in "$REAL_PDIR"/provider-*.sh; do
  [ -f "$f" ] || continue
  base="${f##*/}"
  case "$base" in provider-teststub*) continue ;; esac
  tname="${base#provider-}"; tname="${tname%.sh}"
  cname="$( . "$f" >/dev/null 2>&1; printf '%s' "${PROVIDER_CLI_NAME:-}" )"
  for word in "$tname" "$cname"; do
    [ -n "$word" ] || continue
    if grep -qiF -- "$word" "$ENGINE"; then no "V: engine names '$word' (from $base)"; else ok "V: engine does not name '$word'"; fi
  done
done

echo "== B: blocked here — the repo a routed edit would run in =="
BDIR="$TMP/providers-b"; mkdir -p "$BDIR"
make_stub bwriter 'LOGGED-IN-OK' "$PIN_HELP" pass
write_provider "$BDIR" bwriter cmd "--pin-a --pin-b" unknown
add_perm_probe "$BDIR" bwriter
make_stub breader 'LOGGED-IN-OK' 'usage: stub [--pin-a]' pass
write_provider "$BDIR" breader cmd "--pin-a --pin-b" unknown
BREPO="$TMP/blocked-repo"
git init -q "$BREPO"
mkdir -p "$BREPO/.claude"
BLOCAL="$BREPO/.claude/settings.local.json"
printf '%s\n' '{"permissions":{"allow":["Bash"]}}' > "$BLOCAL"
BREPO_REAL="$(cd "$BREPO" && pwd -P)"
# b_blocked_line <engine> — the line under bwriter's row, run from $BREPO.
b_blocked_line() {
  CHECK_CWD="$BREPO"; RUN_ENGINE="$1"
  run_check "$TMP/b.out" LOOMWRIGHT_PROVIDERS_DIR="$BDIR" >/dev/null
  CHECK_CWD="$CLEAN_REPO"; RUN_ENGINE="$ENGINE"
  hint_of "$TMP/b.out" bwriter
}
B_LINE="$(b_blocked_line "$ENGINE")"
case "$B_LINE" in
  "    blocked here: write_repo_settings_present — "?*) ok "B: a write-seat row in a blocked repo is followed by the blocked here: line" ;;
  *) no "B: a write-seat row in a blocked repo is followed by the blocked here: line (got [$B_LINE])" ;;
esac
has "B: the verdict string is unchanged" "$(row_args "$TMP/b.out" bwriter)" "=> usable for write seats"
case "$(hint_of "$TMP/b.out" breader)" in
  *"blocked here:"*) no "B: a read-only row gets no blocked here: line" ;;
  *) ok "B: a read-only row gets no blocked here: line" ;;
esac
has "B: the read-only row reads usable for read-only seats" "$(row_args "$TMP/b.out" breader)" "=> usable for read-only seats"
has "B: the header names the repo checked" "$(cat "$TMP/b.out")" "repo checked for write-seat blockers: $BREPO_REAL"
assert_eq "B: column-0 rows are still exactly the two provider rows" "2" "$(grep -c '^[^[:space:]].* => ' "$TMP/b.out")"
jq -n '{env: {OTEL_RESOURCE_ATTRIBUTES: "service.name=blocked-repo,service.version=1.0.0"}}' > "$BLOCAL"
B_OK_LINE="$(b_blocked_line "$ENGINE")"
case "$B_OK_LINE" in
  *"blocked here:"*) no "B: the label-only file prints no blocked here: line (got [$B_OK_LINE])" ;;
  *) ok "B: the label-only file prints no blocked here: line" ;;
esac
BNOGIT="$TMP/not-a-repo"; mkdir -p "$BNOGIT"
CHECK_CWD="$BNOGIT"
run_check "$TMP/b-nogit.out" LOOMWRIGHT_PROVIDERS_DIR="$BDIR" >/dev/null
CHECK_CWD="$CLEAN_REPO"
assert_eq "B: outside a git repo the line reads not checked" "    blocked here: not checked (not in a git repo)" "$(hint_of "$TMP/b-nogit.out" bwriter)"
has "B: outside a git repo the header says so" "$(cat "$TMP/b-nogit.out")" "repo checked for write-seat blockers: none (not in a git repo)"
# write-run.sh --check-repo giving no answer: a scratch copy of the scripts dir whose
# adapters/providers/write-run.sh is a stub that prints nothing.
NOANS_D="$TMP/noanswer-scripts"; mkdir -p "$NOANS_D/adapters/providers"
cp "$ENGINE" "$NOANS_D/setup-providers.sh"
_ln=(); for f in "$HERE/adapters"/*; do [ "${f##*/}" = providers ] || _ln+=("$f"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$NOANS_D/adapters/"
_ln=(); for f in "$HERE/adapters/providers"/*; do [ "${f##*/}" = write-run.sh ] || _ln+=("$f"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$NOANS_D/adapters/providers/"
printf '#!/usr/bin/env bash\nexit 0\n' > "$NOANS_D/adapters/providers/write-run.sh"
assert_eq "B: write-run.sh --check-repo giving no answer reads not checked" "    blocked here: not checked (write-run.sh --check-repo gave no answer)" "$(b_blocked_line "$NOANS_D/setup-providers.sh")"
rm -f "$NOANS_D/adapters/providers/write-run.sh"
assert_eq "B: a missing write-run.sh reads not checked" "    blocked here: not checked (write-run.sh is missing beside the provider launcher)" "$(b_blocked_line "$NOANS_D/setup-providers.sh")"
# Mutation control: the `blocked here:` printf removed must turn B red.
printf '%s\n' '{"permissions":{"allow":["Bash"]}}' > "$BLOCAL"
MUT_D="$TMP/mut-blocked"; mkdir -p "$MUT_D"; ln -s "$HERE/adapters" "$MUT_D/adapters"
awk '{ if (index($0, "printf '\''    blocked here: %s")) sub(/printf .*;;/, ": ;;"); print }' "$ENGINE" > "$MUT_D/setup-providers.sh"
if [ ! -s "$MUT_D/setup-providers.sh" ] || cmp -s "$MUT_D/setup-providers.sh" "$ENGINE" || ! bash -n "$MUT_D/setup-providers.sh" 2>/dev/null; then
  no "MUTATION CONTROL no-blocked-line: mutant is empty, identical or does not parse — control inconclusive"
else
  case "$(b_blocked_line "$MUT_D/setup-providers.sh")" in
    *"blocked here:"*) no "MUTATION CONTROL no-blocked-line: B still passes against the mutant" ;;
    *) ok "MUTATION CONTROL no-blocked-line: B is red against the mutant" ;;
  esac
fi

# ---- NS. --no-smoke: no model call, nothing graded -----------------------------------------
# Fresh stubs (their own marks) so a mark left by an earlier case cannot pass or fail this one.
NDIR="$TMP/providers-nosmoke"; mkdir -p "$NDIR"
make_stub nswriter    'LOGGED-IN-OK'  "$PIN_HELP" pass
make_stub nsnotlogged 'NOT-LOGGED-IN' "$PIN_HELP" pass
make_stub nsviasmoke  'unused'        "$PIN_HELP" pass
write_provider "$NDIR" nswriter    cmd  "--pin-a --pin-b" yes
write_provider "$NDIR" nsnotlogged cmd  "--pin-a"         unknown
write_provider "$NDIR" nsviasmoke  none "--pin-a"         unknown
write_provider "$NDIR" nsabsent    cmd  "--pin-a"         unknown
add_perm_probe "$NDIR" nswriter
# n_run <engine> <outfile> — the engine's check --no-smoke over the N providers.
n_run() {
  ( cd "$CHECK_CWD" && env HOME="$THOME" TMPDIR="$ETMP" PATH="$BIN:$PATH" LOOMWRIGHT_PROVIDERS_DIR="$NDIR" \
    LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$TMP/vc-nosmoke/verdicts.tsv" \
    LOOMWRIGHT_PROVIDER_SMOKE_TIMEOUT=20 LOOMWRIGHT_PROVIDER_QUICK_TIMEOUT=10 \
    bash "$1" check --no-smoke ) > "$2" 2>"$2.err" </dev/null
  echo $?
}
assert_eq "NS: check --no-smoke exits 0" "0" "$(n_run "$ENGINE" "$TMP/n.out")"
for n in nswriter nsnotlogged nsviasmoke; do
  # The stub marks under its provider NAME (make_stub's CLI=), not its binary name.
  [ ! -e "$MARK/$n.smoke-ran" ] && [ ! -e "$MARK/$n.perm-ran" ] && ok "NS: $n got no model call (no smoke, no permission probe)" \
    || no "NS: $n got a model call under --no-smoke"
done
has "NS: a logged-in CLI is not graded" "$(row_args "$TMP/n.out" nswriter)" "headless: not run (--no-smoke) · permissions: pin flags advertised (unverified) · browser yes => not graded (no model call)"
has "NS: a shown logout is still a verdict" "$(row_args "$TMP/n.out" nsnotlogged)" "=> not usable: auth"
has "NS: a smoke-only CLI is not graded" "$(row_args "$TMP/n.out" nsviasmoke)" "auth: unknown (smoke not run) · headless: not run (--no-smoke)"
has "NS: a smoke-only CLI's verdict" "$(row_args "$TMP/n.out" nsviasmoke)" "=> not graded (no model call)"
has "NS: an absent CLI still reads not installed" "$(row_args "$TMP/n.out" nsabsent)" "installed: no => not usable: installed"
has "NS: the header says no model call is made" "$(cat "$TMP/n.out")" "mode: --no-smoke — no model call is made"
lacks "NS: no row is usable without a model call" "$(cat "$TMP/n.out")" "=> usable for"
assert_eq "NS: an unknown check flag is a usage error" "64" "$( (bash "$ENGINE" check --smoke-less) >/dev/null 2>&1; echo $?)"
assert_eq "NS: --no-smoke and --reuse together are a usage error" "64" "$( (bash "$ENGINE" check --no-smoke --reuse) >/dev/null 2>&1; echo $?)"
lacks "NS: a not graded row carries no downgraded: line (AC3)" "$(notes_of "$TMP/n.out" nswriter)" "downgraded:"
has "NS: a shown logout under --no-smoke is still named" "$(notes_of "$TMP/n.out" nsnotlogged)" "    downgraded: auth — not_logged_in"
assert_eq "NS: --no-smoke records no verdict (no cache written)" "absent" "$([ -e "$TMP/vc-nosmoke" ] && echo present || echo absent)"
# Mutation control: the --no-smoke skip removed must turn N red (the smoke runs).
MUT_N="$TMP/mut-nosmoke"; mkdir -p "$MUT_N"; ln -s "$HERE/adapters" "$MUT_N/adapters"
awk '{ if (index($0, "[ \"$NO_SMOKE\" = \"1\" ] && skip_smoke=")) next; print }' "$ENGINE" > "$MUT_N/setup-providers.sh"
if [ ! -s "$MUT_N/setup-providers.sh" ] || cmp -s "$MUT_N/setup-providers.sh" "$ENGINE" || ! bash -n "$MUT_N/setup-providers.sh" 2>/dev/null; then
  no "MUTATION CONTROL no-smoke-skip: mutant is empty, identical or does not parse — control inconclusive"
else
  n_run "$MUT_N/setup-providers.sh" "$TMP/n-mut.out" >/dev/null
  if [ -e "$MARK/nswriter.smoke-ran" ]; then ok "MUTATION CONTROL no-smoke-skip: NS is red against the mutant (the smoke ran)"
  else no "MUTATION CONTROL no-smoke-skip: NS still passes against the mutant: $(row_args "$TMP/n-mut.out" nswriter) $(head -c 200 "$TMP/n-mut.out.err")"; fi
fi

# ---- RU. check --reuse: a fresh write-seat verdict for the same version stands -------------
echo "== RU: check --reuse =="
umask 022   # so a cache written without the temp file + chmod would read 0644, not 0600
UDIR="$TMP/providers-reuse"; mkdir -p "$UDIR"
make_stub uwriter 'LOGGED-IN-OK' "$PIN_HELP" pass
make_stub ureader 'LOGGED-IN-OK' 'usage: stub [--pin-a]' pass
write_provider "$UDIR" uwriter cmd "--pin-a --pin-b" yes
add_perm_probe "$UDIR" uwriter
write_provider "$UDIR" ureader cmd "--pin-a --pin-b" no
UC="$TMP/vc-reuse/sub/verdicts.tsv"
# u_run <outfile> <flag or ""> [ENV=VAL ...] — a check over the RU providers with the RU cache.
u_run() {
  local out="$1" flag="$2"; shift 2
  run_check_flag "$out" "$flag" LOOMWRIGHT_PROVIDERS_DIR="$UDIR" LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$UC" "$@"
}
# entry_of <cache> <name> — the provider's cache line(s)
entry_of() { awk -F'\t' -v n="$2" '$1 == "v1" && $2 == n' "$1" 2>/dev/null; }
# set_field <cache> <name> <field-no> <value> — rewrite one field of the provider's cache line(s)
set_field() {
  awk -F'\t' -v OFS='\t' -v n="$2" -v k="$3" -v val="$4" '$1 == "v1" && $2 == n { $k = val } { print }' "$1" > "$1.t" \
    && cat "$1.t" > "$1" && rm -f "$1.t"
}
# reprobed <name> <before> — "reprobed" when the stub recorded a new smoke since <before>, else "reused"
reprobed() { if [ "$(ncalls "$1" smokes)" -gt "$2" ]; then echo reprobed; else echo reused; fi; }

assert_eq "RU: a full check exits 0" "0" "$(u_run "$TMP/u0.out" "")"
U_WROW="$(row_args "$TMP/u0.out" uwriter)"; U_RROW="$(row_args "$TMP/u0.out" ureader)"
has "RU: fixture uwriter is graded usable for write seats" "$U_WROW" "=> usable for write seats"
has "RU: fixture ureader is graded usable for read-only seats" "$U_RROW" "=> usable for read-only seats"
assert_eq "RU/CW: the full check wrote one cache line per graded row" "2" "$(awk -F'\t' '$1 == "v1"' "$UC" 2>/dev/null | wc -l | tr -d ' ')"
assert_eq "CW: the cache is mode 600 (temp file + chmod, then mv; AC7)" "-rw-------" "$(ls -l "$UC" 2>/dev/null | cut -c1-10)"
assert_eq "CW: no temp file is left beside the cache" "verdicts.tsv" "$(ls -A "$TMP/vc-reuse/sub" 2>/dev/null)"
U_ENTRY="$(entry_of "$UC" uwriter)"

w0="$(ncalls uwriter smokes)"; p0="$(ncalls uwriter perms)"; r0="$(ncalls ureader smokes)"
assert_eq "RU: check --reuse exits 0" "0" "$(u_run "$TMP/u1.out" --reuse)"
assert_eq "RU: a fresh write-seat verdict is reused: no smoke (AC5)" "$w0" "$(ncalls uwriter smokes)"
assert_eq "RU: ... and no permission probe (AC5)" "$p0" "$(ncalls uwriter perms)"
assert_eq "RU: the reused row is the recorded row (AC5)" "$U_WROW" "$(row_args "$TMP/u1.out" uwriter)"
case "$(notes_of "$TMP/u1.out" uwriter)" in
  "    reused: uwriter: verdict recorded "*", 0 min ago, CLI version 9.9.9-uwriter, reuse window 15 min (no model call made)") ok "RU: a reused: line names the provider, time, age, version and window (AC6)" ;;
  *) no "RU: a reused: line names the provider, time, age, version and window (AC6) (got [$(notes_of "$TMP/u1.out" uwriter)])" ;;
esac
assert_eq "RU: a cached usable for read-only seats verdict is always re-probed (AC5)" "reprobed" "$(reprobed ureader "$r0")"
lacks "RU: ... and never shown as reused" "$(notes_of "$TMP/u1.out" ureader)" "reused:"
assert_eq "RU: a --reuse run carries the reused entry over unchanged (AC7)" "$U_ENTRY" "$(entry_of "$UC" uwriter)"

# An entry recorded 2 minutes ago: reused, and its original time kept (reuse never stretches the window).
NOW="$(date +%s)"
set_field "$UC" uwriter 5 "$((NOW - 120))"; set_field "$UC" uwriter 6 "T-MINUS-120"
U_OLD="$(entry_of "$UC" uwriter)"
w0="$(ncalls uwriter smokes)"
u_run "$TMP/u2.out" --reuse >/dev/null
assert_eq "RU: a 2-minute-old entry is reused" "reused" "$(reprobed uwriter "$w0")"
has "RU: ... its reused: line says when it was recorded and its age" "$(notes_of "$TMP/u2.out" uwriter)" "verdict recorded T-MINUS-120, 2 min ago"
assert_eq "RU: ... and the cache keeps its original time (AC7)" "$U_OLD" "$(entry_of "$UC" uwriter)"
w0="$(ncalls uwriter smokes)"
u_run "$TMP/u3.out" --reuse LOOMWRIGHT_PROVIDER_VERDICT_REUSE_MINUTES=abc >/dev/null
assert_eq "RU: a non-numeric window falls back to the default (reused)" "reused" "$(reprobed uwriter "$w0")"
w0="$(ncalls uwriter smokes)"
u_run "$TMP/u4.out" --reuse LOOMWRIGHT_PROVIDER_VERDICT_REUSE_MINUTES=1 >/dev/null
assert_eq "RU: an entry older than the window (N=1, 2 min old) is re-probed (AC5)" "reprobed" "$(reprobed uwriter "$w0")"
lacks "RU: ... and not shown as reused" "$(notes_of "$TMP/u4.out" uwriter)" "reused:"
case "$(entry_of "$UC" uwriter)" in
  *"T-MINUS-120"*) no "RU: a re-probed row replaces its cache entry (AC7)" ;;
  *) ok "RU: a re-probed row replaces its cache entry (AC7)" ;;
esac
# u_case <label> <field-no> <value> — a fresh entry with one field changed must be re-probed.
u_case() {
  local w
  u_run "$TMP/u-seed.out" "" >/dev/null   # a fresh write-seat entry
  set_field "$UC" uwriter "$2" "$3"
  w="$(ncalls uwriter smokes)"
  u_run "$TMP/u-case.out" --reuse >/dev/null
  assert_eq "RU: $1 is re-probed (AC5)" "reprobed" "$(reprobed uwriter "$w")"
}
NOW="$(date +%s)"
u_case "an entry older than 15 minutes" 5 "$((NOW - 16 * 60))"
u_case "an entry with a future time" 5 "$((NOW + 600))"
u_case "an entry for a different CLI version" 4 "0.0.1-other"
u_case "an entry whose verdict is usable for read-only seats" 7 "usable for read-only seats"
u_case "an entry recorded under a different providers dir" 3 "$UDIR-elsewhere"
case "$(awk -F'\t' '$1 == "v1" { print $3 }' "$UC")" in
  *"$UDIR-elsewhere"*) ok "CW: another providers dir's line is kept when this dir's lines are replaced" ;;
  *) no "CW: another providers dir's line is kept when this dir's lines are replaced" ;;
esac
u_run "$TMP/u-seed.out" "" >/dev/null
w0="$(ncalls uwriter smokes)"
u_run "$TMP/u5.out" "" >/dev/null
assert_eq "RU: check with no flag always re-probes (AC7)" "reprobed" "$(reprobed uwriter "$w0")"
printf 'not a cache line\n{{{\n' > "$UC"
w0="$(ncalls uwriter smokes)"
assert_eq "RU: an unparseable cache still exits 0" "0" "$(u_run "$TMP/u6.out" --reuse)"
assert_eq "RU: an unparseable cache means a full re-probe (AC5)" "reprobed" "$(reprobed uwriter "$w0")"
assert_eq "CW: ... and is replaced by well-formed lines only" "2" "$(wc -l < "$UC" | tr -d ' ')"
rm -f "$UC"
w0="$(ncalls uwriter smokes)"
u_run "$TMP/u7.out" --reuse >/dev/null
assert_eq "RU: a missing cache means a full re-probe (AC5)" "reprobed" "$(reprobed uwriter "$w0")"
chmod 666 "$UC"
w0="$(ncalls uwriter smokes)"
u_run "$TMP/u8.out" --reuse >/dev/null
assert_eq "RU: a cache others can write is never trusted for reuse" "reprobed" "$(reprobed uwriter "$w0")"
assert_eq "CW: ... and the rewrite restores mode 600" "-rw-------" "$(ls -l "$UC" 2>/dev/null | cut -c1-10)"
# A full check under ANOTHER providers dir carries this dir's lines over only from a trusted
# cache: an untrusted one (group-writable, so a forged write-seat line could sit in it) is
# replaced by that run's lines alone, so the forged line can never be laundered into a
# mode-600 file that a later --reuse under this dir trusts.
ODIR="$TMP/providers-other"; mkdir -p "$ODIR"
u_run "$TMP/u-trust-seed.out" "" >/dev/null   # a fresh write-seat line for $UDIR, mode 600
u_run "$TMP/u-trust-other.out" "" LOOMWRIGHT_PROVIDERS_DIR="$ODIR" >/dev/null
w0="$(ncalls uwriter smokes)"
u_run "$TMP/u-trust-ctl.out" --reuse >/dev/null
assert_eq "CW: control: a trusted cache keeps another dir's line through a full check, and it is reused" "reused" "$(reprobed uwriter "$w0")"
u_run "$TMP/u-forge-seed.out" "" >/dev/null
chmod 620 "$UC"                               # the "forged" line now sits in an untrusted cache
u_run "$TMP/u-forge-other.out" "" LOOMWRIGHT_PROVIDERS_DIR="$ODIR" >/dev/null
assert_eq "CW: a full check under another dir does not copy an untrusted cache's lines" "" "$(entry_of "$UC" uwriter)"
assert_eq "CW: ... it writes a mode-600 cache" "-rw-------" "$(ls -l "$UC" 2>/dev/null | cut -c1-10)"
assert_eq "CW: ... and leaves no temp file beside it" "verdicts.tsv" "$(ls -A "$TMP/vc-reuse/sub" 2>/dev/null)"
w0="$(ncalls uwriter smokes)"
u_run "$TMP/u-forge-reuse.out" --reuse >/dev/null
assert_eq "CW: ... so --reuse under the forged entry's dir re-probes" "reprobed" "$(reprobed uwriter "$w0")"
# A window with a leading zero is base 10 everywhere: shown and applied as one number.
u_run "$TMP/u-oct-seed.out" "" >/dev/null
w0="$(ncalls uwriter smokes)"
u_run "$TMP/u-oct10.out" --reuse LOOMWRIGHT_PROVIDER_VERDICT_REUSE_MINUTES=010 >/dev/null
assert_eq "RU: window 010 reuses a fresh entry" "reused" "$(reprobed uwriter "$w0")"
has "RU: ... its reused: line reads window 10 min" "$(notes_of "$TMP/u-oct10.out" uwriter)" "reuse window 10 min (no model call made)"
has "RU: ... and the header reads less than 10 min" "$(cat "$TMP/u-oct10.out")" "less than 10 min ago"
w0="$(ncalls uwriter smokes)"
u_run "$TMP/u-oct08.out" --reuse LOOMWRIGHT_PROVIDER_VERDICT_REUSE_MINUTES=08 >/dev/null
assert_eq "RU: window 08 reuses a fresh entry (not an octal error)" "reused" "$(reprobed uwriter "$w0")"
has "RU: ... its reused: line reads window 8 min" "$(notes_of "$TMP/u-oct08.out" uwriter)" "reuse window 8 min (no model call made)"
lacks "RU: ... and no arithmetic error reaches stderr" "$(cat "$TMP/u-oct08.out.err")" "value too great"
# 2 minutes old under window 01 (= 1 min): out of the window, re-probed.
set_field "$UC" uwriter 5 "$(( $(date +%s) - 120 ))"
w0="$(ncalls uwriter smokes)"
u_run "$TMP/u-oct01.out" --reuse LOOMWRIGHT_PROVIDER_VERDICT_REUSE_MINUTES=01 >/dev/null
assert_eq "RU: a 2-minute-old entry under window 01 is re-probed" "reprobed" "$(reprobed uwriter "$w0")"

# ---- CW. a cache that cannot be written changes nothing but the one header note ------------
echo "== CW: verdict cache write failures =="
# cw_rows <outfile> — the two RU rows, to compare against a recorded run's
cw_rows() { printf '%s\n%s' "$(row_args "$1" uwriter)" "$(row_args "$1" ureader)"; }
LDIR="$TMP/vc-link"; mkdir -p "$LDIR"
printf 'keep\n' > "$LDIR/target.txt"
ln -s "$LDIR/target.txt" "$LDIR/verdicts.tsv"
assert_eq "CW: a symlinked cache path: exit 0 (AC7)" "0" "$(u_run "$TMP/cw-link.out" "" LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$LDIR/verdicts.tsv")"
assert_eq "CW: ... the link's target is untouched" "keep" "$(cat "$LDIR/target.txt")"
assert_eq "CW: ... the link is still a link" "link" "$([ -L "$LDIR/verdicts.tsv" ] && echo link || echo replaced)"
assert_eq "CW: ... nothing else appeared beside it" "$(printf 'target.txt\nverdicts.tsv')" "$(ls -A "$LDIR" | env LC_ALL=C sort)"
assert_eq "CW: ... every row is unchanged" "$(cw_rows "$TMP/u0.out")" "$(cw_rows "$TMP/cw-link.out")"
assert_eq "CW: ... exactly one header note says the verdicts were not recorded" "1" "$(grep -c '^  verdicts: not recorded — ' "$TMP/cw-link.out")"
w0="$(ncalls uwriter smokes)"
u_run "$TMP/cw-link-reuse.out" --reuse LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$LDIR/verdicts.tsv" >/dev/null
assert_eq "CW: a symlinked cache is never read for reuse" "reprobed" "$(reprobed uwriter "$w0")"
RODIR="$TMP/vc-ro"; mkdir -p "$RODIR"; chmod 555 "$RODIR"
if [ -w "$RODIR" ]; then
  ok "CW: unwritable cache dir case skipped (this user can write a mode-555 dir)"
else
  assert_eq "CW: an unwritable cache dir: exit 0 (AC7)" "0" "$(u_run "$TMP/cw-ro.out" "" LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$RODIR/verdicts.tsv")"
  assert_eq "CW: ... every row is unchanged" "$(cw_rows "$TMP/u0.out")" "$(cw_rows "$TMP/cw-ro.out")"
  assert_eq "CW: ... exactly one header note says the verdicts were not recorded" "1" "$(grep -c '^  verdicts: not recorded — ' "$TMP/cw-ro.out")"
  assert_eq "CW: ... the note comes before the first row (a header note)" "1" \
    "$(awk '/^  verdicts: not recorded — / { print (r ? 0 : 1); exit } /^[^[:space:]].* => / { r = 1 }' "$TMP/cw-ro.out")"
  assert_eq "CW: ... no file was written there" "" "$(ls -A "$RODIR")"
fi
chmod 755 "$RODIR"
# No cache location at all: the override, XDG_CACHE_HOME and HOME all unset (env -u, a nested
# env so its options are parsed — BSD and GNU env both stop option parsing at an assignment).
assert_eq "CW: no cache location: exit 0" "0" "$(u_run "$TMP/cw-noloc.out" "" env -u LOOMWRIGHT_PROVIDER_VERDICT_CACHE -u XDG_CACHE_HOME -u HOME)"
assert_eq "CW: ... every row is unchanged" "$(cw_rows "$TMP/u0.out")" "$(cw_rows "$TMP/cw-noloc.out")"
assert_eq "CW: ... exactly one header note names no cache location" "1" "$(grep -c '^  verdicts: not recorded — no cache location (LOOMWRIGHT_PROVIDER_VERDICT_CACHE, XDG_CACHE_HOME and HOME unset)' "$TMP/cw-noloc.out")"
# A cache path that exists as a directory: never written into, never replaced.
DDIR="$TMP/vc-dir"; mkdir -p "$DDIR/verdicts.tsv"
assert_eq "CW: a cache path that is a directory: exit 0" "0" "$(u_run "$TMP/cw-dir.out" "" LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$DDIR/verdicts.tsv")"
assert_eq "CW: ... every row is unchanged" "$(cw_rows "$TMP/u0.out")" "$(cw_rows "$TMP/cw-dir.out")"
assert_eq "CW: ... exactly one header note says it is not a regular file" "1" "$(grep -c "^  verdicts: not recorded — $DDIR/verdicts.tsv is not a regular file" "$TMP/cw-dir.out")"
assert_eq "CW: ... it is still an empty directory and nothing appeared beside it" "dir||verdicts.tsv" \
  "$([ -d "$DDIR/verdicts.tsv" ] && [ ! -L "$DDIR/verdicts.tsv" ] && echo dir || echo replaced)|$(ls -A "$DDIR/verdicts.tsv" 2>/dev/null)|$(ls -A "$DDIR")"
lacks "CW: a recorded run prints no not-recorded note" "$(cat "$TMP/u0.out")" "verdicts: not recorded"
# A cache dir group/other-writable without the sticky bit: anyone there could swap the temp file
# or the cache, so it is never written or read (an existing cache in it untouched, not reused).
GWDIR="$TMP/vc-gw"; mkdir -p "$GWDIR"
u_run "$TMP/cw-gw-seed.out" "" LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$GWDIR/verdicts.tsv" >/dev/null
GW_BEFORE="$(cat "$GWDIR/verdicts.tsv" 2>/dev/null)"
[ -n "$GW_BEFORE" ] && ok "CW: fixture: a trusted dir's cache was recorded" || no "CW: fixture: a trusted dir's cache was recorded"
chmod 777 "$GWDIR"
w0="$(ncalls uwriter smokes)"
assert_eq "CW: a group/other-writable non-sticky cache dir: exit 0" "0" "$(u_run "$TMP/cw-gw.out" --reuse LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$GWDIR/verdicts.tsv")"
assert_eq "CW: ... its cache is never read for reuse" "reprobed" "$(reprobed uwriter "$w0")"
assert_eq "CW: ... every row is unchanged" "$(cw_rows "$TMP/u0.out")" "$(cw_rows "$TMP/cw-gw.out")"
assert_eq "CW: ... exactly one header note names the dir" "1" "$(grep -c "^  verdicts: not recorded — $GWDIR is writable by group or others without the sticky bit" "$TMP/cw-gw.out")"
assert_eq "CW: ... the cache is untouched and nothing else appeared" "$GW_BEFORE|verdicts.tsv" "$(cat "$GWDIR/verdicts.tsv")|$(ls -A "$GWDIR")"
rm -f "$GWDIR/verdicts.tsv"
u_run "$TMP/cw-gw2.out" "" LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$GWDIR/verdicts.tsv" >/dev/null
assert_eq "CW: ... a would-be cache path there is never created" "" "$(ls -A "$GWDIR")"
# A sticky shared dir (the /tmp shape) is accepted: others cannot rename or remove our files there.
chmod 1777 "$GWDIR"
u_run "$TMP/cw-sticky.out" "" LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$GWDIR/verdicts.tsv" >/dev/null
lacks "CW: a sticky group/other-writable dir is accepted" "$(cat "$TMP/cw-sticky.out")" "verdicts: not recorded"
assert_eq "CW: ... and the cache is written there, mode 600, no temp left" "-rw-------|verdicts.tsv" "$(ls -l "$GWDIR/verdicts.tsv" 2>/dev/null | cut -c1-10)|$(ls -A "$GWDIR")"
chmod 755 "$GWDIR"
# The cache dir's OWNER can rename or remove any file in it, sticky bit or not: only a dir this
# user or root owns is trusted. Root-owned sticky (the real /tmp, a symlink to /private/tmp on
# macOS, judged by its target) is accepted; the user-owned 1777 dir above already was.
RT_CACHE="/tmp/lw-provider-verdicts-test.$RUN_TAG.tsv"
if [ -n "$(find -H /tmp -prune -user 0 -perm -1000 -print 2>/dev/null)" ] && [ ! -e "$RT_CACHE" ]; then
  u_run "$TMP/cw-rootsticky.out" "" LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$RT_CACHE" >/dev/null
  lacks "CW: a root-owned sticky dir (/tmp) is accepted" "$(cat "$TMP/cw-rootsticky.out")" "verdicts: not recorded"
  assert_eq "CW: ... and the cache is written there, mode 600" "-rw-------" "$(ls -l "$RT_CACHE" 2>/dev/null | cut -c1-10)"
  rm -f "$RT_CACHE"
else
  ok "CW: root-owned sticky dir case skipped (/tmp is not root-owned sticky here)"
fi
# A dir another non-root user owns: needs a second uid, so borrow an existing system dir
# read-only (nothing can be written there by this user anyway); skipped when there is none.
OTHER_DIR="$(find /var /private/var -maxdepth 2 -type d ! -user 0 ! -user "$(id -u)" -print 2>/dev/null | while IFS= read -r d; do [ -L "$d" ] || { printf '%s' "$d"; break; }; done)"
if [ -n "$OTHER_DIR" ] && [ ! -e "$OTHER_DIR/verdicts.tsv" ]; then
  assert_eq "CW: a cache dir owned by another user: exit 0" "0" "$(u_run "$TMP/cw-other.out" "" LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$OTHER_DIR/verdicts.tsv")"
  assert_eq "CW: ... every row is unchanged" "$(cw_rows "$TMP/u0.out")" "$(cw_rows "$TMP/cw-other.out")"
  assert_eq "CW: ... exactly one header note names the owner refusal" "1" "$(grep -c "^  verdicts: not recorded — $OTHER_DIR is owned by another user" "$TMP/cw-other.out")"
else
  ok "CW: other-owner cache dir case skipped (no dir owned by another non-root user under /var)"
fi
# The temp file is created only at write time: mid-probe, nothing sits beside the cache.
PKDIR="$TMP/providers-peek"; mkdir -p "$PKDIR" "$TMP/vc-peek"
make_stub upeek 'LOGGED-IN-OK' "$PIN_HELP" peek
write_provider "$PKDIR" upeek cmd "--pin-a --pin-b" unknown
printf '%s' "$TMP/vc-peek" > "$MARK/peek-dir"
u_run "$TMP/cw-peek.out" "" LOOMWRIGHT_PROVIDERS_DIR="$PKDIR" LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$TMP/vc-peek/verdicts.tsv" >/dev/null
assert_eq "CW: fixture: the peeking stub's smoke ran" "1" "$(ncalls upeek smokes)"
assert_eq "CW: no temp file exists beside the cache while a provider is mid-probe" "" "$( [ -f "$MARK/upeek.peek" ] && cat "$MARK/upeek.peek" || echo "(no peek recorded)")"
assert_eq "CW: ... and the cache is written once probing ends" "verdicts.tsv" "$(ls -A "$TMP/vc-peek")"

echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
