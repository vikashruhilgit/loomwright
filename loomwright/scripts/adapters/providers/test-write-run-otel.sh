#!/usr/bin/env bash
# test-write-run-otel.sh — the telemetry hook and write-run.sh TOGETHER. In a
# telemetry-on repo the SessionStart hook set-otel-resource-attrs.sh writes a
# label-only local settings file at the repo root; a routed write seat must
# still launch there, and every other shape of that file must still refuse.
# Runs the REAL hook (never a hand-written copy of its output) in a scratch git
# repo under a scratch HOME, then write-run.sh's --check-repo mode and its write
# mode with a stub provider. Same harness conventions as test-write-run.sh: the
# test writes its OWN provider-table entry beside a scratch copy of write-run.sh
# (every per-run name carries RUN_TAG, this run's pid), the stub
# CLI is baked per scenario, and HOME is a scratch dir whose user-scope
# egress.json grants the stub provider for the scratch repo's pinned slug.
#
# Covers:
#   C1. the real hook, telemetry on (scratch HOME), writes the label-only file
#       (`env` only, `env.OTEL_RESOURCE_ATTRIBUTES` only, a string);
#       `--check-repo` reads {"repo_check":"ok"}; write mode with a stub
#       provider launches (ok, edits kept), and the hook's file is untouched
#   C2. the hook's file plus a `permissions` key / plus a `hooks` key / plus a
#       second `env` key / an unparsable file -> write_repo_settings_present
#       from --check-repo; the `permissions` shape refuses write mode too (the
#       CLI never starts)
#   A1. the other refused shapes: another top-level key, a non-string value,
#       `env` not an object, two JSON documents, a symlink to a label-only
#       file, and jq missing from PATH (the label-only file then refuses too)
#   B1. --check-repo: one JSON line, exit 0, reads no grant (HOME without one),
#       writes nothing (its TMPDIR stays empty, the tree unchanged); a shared
#       settings.json with a `permissions` key refuses through the same rule;
#       usage errors exit 2 (another flag, --restore with it, a subdir, no
#       --worktree); the rule has one home (setup-providers.sh and
#       setup-routing.sh call --check-repo and carry no copy of it)
#   B4. a dirty tree never reads write_tree_dirty in --check-repo
#   M.  mutation controls, each on a scratch copy of write-run.sh, gated
#       (non-empty, differs, bash -n) — each must turn its own leg red:
#       accept rule replaced by the old refusal on existence (C1 ok leg);
#       the env-holds-only-OTEL_RESOURCE_ATTRIBUTES clause dropped (extra env
#       key leg); the only-top-level-key-is-env clause dropped (permissions
#       and hooks legs); a jq parse failure treated as accept (unparsable leg)
#
# Exit 0 = all pass, 1 = any failure.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WRITE="$HERE/write-run.sh"
HOOK="$(cd "$HERE/../.." && pwd)/set-otel-resource-attrs.sh"
BASH_BIN="$(command -v bash)"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then ok "$label"; else no "$label (expected [$expected] got [$actual])"; fi
}

if ! command -v jq >/dev/null 2>&1; then
  echo "test-write-run-otel.sh: jq is required to run this suite"; echo "RESULT: 0 passed, 1 failed"; exit 1
fi
for f in "$WRITE" "$HOOK"; do
  if [ ! -f "$f" ]; then
    echo "test-write-run-otel.sh: $f not found"; echo "RESULT: 0 passed, 1 failed"; exit 1
  fi
done

TMP="$(mktemp -d)"
TMP="$(cd "$TMP" && pwd -P)"
# From here on HERE is a scratch copy of the providers folder: this suite writes provider files beside the
# script it runs, and never into the checkout (plugin-copy-lib.sh says why).
. "$HERE/../../plugin-copy-lib.sh"
SCRIPTS="$(plugin_scripts_copy "$TMP/plugin")" || { echo "test-write-run-otel.sh: could not copy the plugin scripts"; echo "RESULT: 0 passed, 1 failed"; rm -rf "$TMP"; exit 1; }
HERE="$SCRIPTS/adapters/providers"
WRITE="$HERE/write-run.sh"
HOOK="$SCRIPTS/set-otel-resource-attrs.sh"
RUN_TAG="$$"
CLI="loomwright-test-otel-cli-$RUN_TAG"
# Digits only, so the name passes write-run.sh's provider-name allowlist.
P_MAIN="teststub${RUN_TAG}99000011"
F_MAIN="$HERE/provider-$P_MAIN.sh"
cleanup() {
  chmod -R u+rwx "$TMP" 2>/dev/null
  rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# ---- scratch HOME (telemetry on, grants), repo -----------------------------------
export HOME="$TMP/home"
mkdir -p "$HOME/.claude/loomwright"
printf '[user]\n\tname = otel-test\n\temail = otel-test@example.invalid\n[commit]\n\tgpgsign = false\n' > "$HOME/.gitconfig"
# The telemetry flag comes from the scratch HOME's user settings, as on a real
# telemetry-on machine; the inherited env flag is scrubbed for the hook call.
jq -n '{env: {CLAUDE_CODE_ENABLE_TELEMETRY: "1"}}' > "$HOME/.claude/settings.json"
SLUG="otel-test-owner/otel-test-repo"
jq -n --arg s "$SLUG" --arg m "$P_MAIN" \
  '{schema_version: 1, repos: {($s): {providers: [$m], write_grants: {worker: [$m]}}}}' > "$HOME/.claude/loomwright/egress.json"

REPO="$TMP/repo"
mkdir -p "$REPO"
git -C "$REPO" init -q
git -C "$REPO" remote add origin "https://github.com/${SLUG}.git"
printf 'original\n' > "$REPO/src.txt"
git -C "$REPO" add -A
git -C "$REPO" commit -q -m "scratch commit"
# The harness settings dir is ignored, as in the plugin's own repo (an
# untracked, non-ignored file there would read write_tree_dirty first).
mkdir -p "$REPO/.git/info"; printf '.claude/\n' >> "$REPO/.git/info/exclude"
SDIR="$REPO/.claude"
LOCAL="$SDIR/settings.local.json"
PRE="$(git -C "$REPO" rev-parse HEAD)"
PROMPT="$TMP/prompt.txt"
printf 'Change src.txt so it reads: provider edit.\n' > "$PROMPT"

# ---- provider-table entry and stub CLI -------------------------------------------
{
  printf '%s\n' '#!/usr/bin/env bash' '# TEST-ONLY provider-table entry written by test-write-run-otel.sh; removed in its EXIT trap.'
  printf 'PROVIDER_CLI_NAME="%s"\n' "$CLI"
  printf '%s\n' 'PROVIDER_WORKSPACE_FLAG=0' 'PROVIDER_HOME_SCRUB=1'
  printf '%s\n' 'provider_build_argv() { PROVIDER_ARGV=("$PROMPT_CONTENT"); }'
  printf '%s\n' 'provider_write_argv() { PROVIDER_ARGV=("$PROMPT_CONTENT"); }'
  printf '%s\n' 'provider_extract_text() { PROVIDER_EXTRACTED="$(cat "$1")"; [ -n "$PROVIDER_EXTRACTED" ]; }'
} > "$F_MAIN"

# mkstub <label> <body-lines...> — a stub CLI in $TMP/stub-<label>/ that first
# records that it ran, then runs the body (cwd = the repo).
mkstub() {
  local label="$1"; shift
  mkdir -p "$TMP/stub-$label"
  {
    printf '%s\n' '#!/usr/bin/env bash'
    printf 'echo ran >> %q\n' "$TMP/ran-$label"
    printf '%s\n' "$@"
  } > "$TMP/stub-$label/$CLI"
  chmod +x "$TMP/stub-$label/$CLI"
}
ran() { [ -e "$TMP/ran-$1" ] && echo yes || echo no; }
run_write() { # run_write <label> — write mode, the label's stub first on PATH
  env PATH="$TMP/stub-$1:$PATH" "$BASH_BIN" "$WRITE" --provider "$P_MAIN" --seat worker \
    --worktree "$REPO" --prompt "$PROMPT" --out "$TMP/out-$1.json" >/dev/null 2>&1
}
jf() { jq -r "$2" "$TMP/out-$1.json" 2>/dev/null; }
tree_state() { git -C "$REPO" status --porcelain --untracked-files=all 2>/dev/null | tr '\n' ' ' | sed 's/ $//'; }
reset_repo() { git -C "$REPO" reset -q --hard "$PRE"; git -C "$REPO" clean -q -ffd; }

# check_status <write-run.sh> — the repo_check value --check-repo prints.
check_status() {
  "$BASH_BIN" "$1" --check-repo --worktree "$REPO" 2>/dev/null | jq -r '.repo_check // "no-json"' 2>/dev/null
}

echo "==== C1: the real hook writes the label-only file; --check-repo ok; write mode launches ===="
rm -rf "$SDIR"
HOOK_RC=0
( cd "$REPO" && env -u CLAUDE_CODE_ENABLE_TELEMETRY -u CLAUDE_ENV_FILE -u CLAUDE_PLUGIN_ROOT -u LOOMWRIGHT_HOST_MODE \
    "$BASH_BIN" "$HOOK" ) >/dev/null 2>&1 || HOOK_RC=$?
assert_eq "C1 the hook exits 0" "0" "$HOOK_RC"
assert_eq "C1 the hook wrote the local settings file" "present" "$( [ -f "$LOCAL" ] && echo present || echo absent)"
assert_eq "C1 the hook's file is label-only (env; OTEL_RESOURCE_ATTRIBUTES; string)" '["env"]|["OTEL_RESOURCE_ATTRIBUTES"]|string' \
  "$(jq -r '[(keys | tojson), (.env | keys | tojson), (.env.OTEL_RESOURCE_ATTRIBUTES | type)] | join("|")' "$LOCAL" 2>/dev/null)"
case "$(jq -r '.env.OTEL_RESOURCE_ATTRIBUTES' "$LOCAL" 2>/dev/null)" in
  service.name=repo,service.version=*) ok "C1 the label names the repo and the plugin version" ;;
  *) no "C1 the label names the repo and the plugin version (got [$(cat "$LOCAL" 2>/dev/null)])" ;;
esac
cp "$LOCAL" "$TMP/hook-written.json"
assert_eq "C1 the tree is clean (the settings dir is ignored)" "" "$(tree_state)"
CHECK_OUT="$("$BASH_BIN" "$WRITE" --check-repo --worktree "$REPO" 2>/dev/null)"; CHECK_RC=$?
assert_eq "C1 --check-repo exits 0 and prints exactly {\"repo_check\":\"ok\"}" '0:{"repo_check":"ok"}' "$CHECK_RC:$CHECK_OUT"
mkstub c1 "printf 'provider edit\\n' > src.txt"
run_write c1
assert_eq "C1 write mode launches with the hook's file in place (ok, stub ran)" "ok:yes" "$(jf c1 .write_status):$(ran c1)"
assert_eq "C1 the provider's edit stays" "provider edit" "$(cat "$REPO/src.txt")"
assert_eq "C1 the hook's file is untouched by the launch" "same" "$(cmp -s "$LOCAL" "$TMP/hook-written.json" && echo same || echo changed)"
reset_repo

# put_local <shape> — the root local settings file in one shape, built from the
# hook's own output (never a hand-written copy of it).
put_local() {
  local base="$TMP/hook-written.json"
  rm -f "$LOCAL"; mkdir -p "$SDIR"
  case "$1" in
    hook)        cp "$base" "$LOCAL" ;;
    permissions) jq '. + {permissions: {allow: ["Bash"]}}' "$base" > "$LOCAL" ;;
    hooks)       jq '. + {hooks: {PreToolUse: []}}' "$base" > "$LOCAL" ;;
    extra_env)   jq '.env += {ANTHROPIC_BASE_URL: "https://example.invalid"}' "$base" > "$LOCAL" ;;
    unparsable)  head -c 20 "$base" > "$LOCAL" ;;
    other_top)   jq '. + {model: "x"}' "$base" > "$LOCAL" ;;
    non_string)  jq '.env.OTEL_RESOURCE_ATTRIBUTES = 1' "$base" > "$LOCAL" ;;
    env_scalar)  printf '{"env":"x"}\n' > "$LOCAL" ;;
    two_docs)    cat "$base" "$base" > "$LOCAL" ;;
    symlink)     cp "$base" "$TMP/label-target.json"; ln -s "$TMP/label-target.json" "$LOCAL" ;;
  esac
}

# The C2 legs as functions over a write-run.sh path, so the mutation controls
# re-run the very same check. Each returns 0 when the leg holds.
leg_hook_ok()     { put_local hook;        [ "$(check_status "$1")" = "ok" ]; }
leg_permissions() { put_local permissions; [ "$(check_status "$1")" = "write_repo_settings_present" ]; }
leg_hooks()       { put_local hooks;       [ "$(check_status "$1")" = "write_repo_settings_present" ]; }
leg_extra_env()   { put_local extra_env;   [ "$(check_status "$1")" = "write_repo_settings_present" ]; }
leg_unparsable()  { put_local unparsable;  [ "$(check_status "$1")" = "write_repo_settings_present" ]; }

echo ""
echo "==== C2: the hook's file plus another key, or unparsable, still refuses ===="
for leg in permissions hooks extra_env unparsable; do
  if "leg_$leg" "$WRITE"; then ok "C2 $leg -> write_repo_settings_present"; else no "C2 $leg -> write_repo_settings_present (got [$(check_status "$WRITE")])"; fi
done
put_local permissions
mkstub c2 'exit 0'
run_write c2
assert_eq "C2 write mode refuses the permissions shape too; the CLI never starts" "write_repo_settings_present:no:[]" \
  "$(jf c2 .write_status):$(ran c2):$(jq -c .changed_files "$TMP/out-c2.json" 2>/dev/null)"
assert_eq "C2 the write-mode notes name the local settings file" "true" "$(jf c2 '.notes | test("settings.local.json")')"

echo ""
echo "==== A1: every other shape refuses; so does a symlink, and jq missing ===="
for shape in other_top non_string env_scalar two_docs symlink; do
  put_local "$shape"
  assert_eq "A1 $shape -> write_repo_settings_present" "write_repo_settings_present" "$(check_status "$WRITE")"
done
# jq missing: a PATH holding only the tools --check-repo itself uses.
NOJQ="$TMP/nojq-bin"; mkdir -p "$NOJQ"
for t in git dirname tr env; do ln -s "$(command -v "$t")" "$NOJQ/$t"; done
put_local hook
NOJQ_OUT="$(env PATH="$NOJQ" "$BASH_BIN" "$WRITE" --check-repo --worktree "$REPO" 2>/dev/null)"
case "$NOJQ_OUT" in
  '{"repo_check":"write_repo_settings_present",'*) ok "A1 jq missing -> the label-only file refuses (write_repo_settings_present)" ;;
  *) no "A1 jq missing -> the label-only file refuses (got [$NOJQ_OUT])" ;;
esac

echo ""
echo "==== B1: --check-repo is the one home of the rule; it reads no grant and writes nothing ===="
put_local hook
CK_TMP="$TMP/check-tmpdir"; mkdir -p "$CK_TMP"
TREE_BEFORE="$(tree_state)"
CK_OUT="$(env HOME="$TMP/no-such-home" TMPDIR="$CK_TMP" PATH="$TMP/stub-c2:$PATH" "$BASH_BIN" "$WRITE" --check-repo --worktree "$REPO" 2>/dev/null)"
assert_eq "B1 ok with no grant anywhere (HOME has none)" '{"repo_check":"ok"}' "$CK_OUT"
assert_eq "B1 one line of output" "1" "$(printf '%s\n' "$CK_OUT" | wc -l | tr -d ' ')"
assert_eq "B1 writes nothing (its TMPDIR stays empty)" "" "$(ls -A "$CK_TMP")"
assert_eq "B1 the tree is unchanged" "$TREE_BEFORE" "$(tree_state)"
assert_eq "B1 starts no CLI (the stub on PATH never ran)" "no" "$(ran c2)"
printf '%s\n' '{"permissions":{"allow":["Bash"]}}' > "$SDIR/settings.json"
B1_OUT="$("$BASH_BIN" "$WRITE" --check-repo --worktree "$REPO" 2>/dev/null)"
assert_eq "B1 a shared settings.json with a permissions key refuses through the same rule" "write_repo_settings_present:true" \
  "$(printf '%s' "$B1_OUT" | jq -r '.repo_check'):$(printf '%s' "$B1_OUT" | jq -r '.notes | test("settings.json")')"
printf '%s\n' '{"env":{"A":"b"}}' > "$SDIR/settings.json"
assert_eq "B1 a settings.json without permissions beside the hook's file is ok" "ok" "$(check_status "$WRITE")"
rm -f "$SDIR/settings.json"
u_rc() { local rc=0; "$BASH_BIN" "$WRITE" "$@" >/dev/null 2>&1 || rc=$?; echo "$rc"; }
assert_eq "B1 usage: --check-repo with --seat exits 2" "2" "$(u_rc --check-repo --worktree "$REPO" --seat worker)"
assert_eq "B1 usage: --check-repo with --restore exits 2" "2" "$(u_rc --check-repo --restore "$PRE" --worktree "$REPO")"
mkdir -p "$REPO/sub"
assert_eq "B1 usage: --check-repo on a subdir exits 2" "2" "$(u_rc --check-repo --worktree "$REPO/sub")"
rmdir "$REPO/sub"
assert_eq "B1 usage: --check-repo with no --worktree exits 2" "2" "$(u_rc --check-repo)"
assert_eq "B1 the accept rule appears once in write-run.sh" "1" "$(grep -c 'keys == \["OTEL_RESOURCE_ATTRIBUTES"\]' "$WRITE")"
for s in setup-providers.sh setup-routing.sh; do
  assert_eq "B1 $s calls --check-repo" "yes" "$(grep -q -- '--check-repo' "$SCRIPTS/$s" && echo yes || echo no)"
  assert_eq "B1 $s carries no copy of the rule" "0" "$(grep -c 'OTEL_RESOURCE_ATTRIBUTES\|settings\.local\.json' "$SCRIPTS/$s")"
done

echo ""
echo "==== B4: a dirty tree is never a --check-repo blocker ===="
printf 'caller edit\n' > "$REPO/src.txt"; printf 'new\n' > "$REPO/untracked.txt"
put_local hook
B4_OUT="$("$BASH_BIN" "$WRITE" --check-repo --worktree "$REPO" 2>/dev/null)"
assert_eq "B4 dirty tree + the hook's file -> ok" '{"repo_check":"ok"}' "$B4_OUT"
put_local permissions
B4_OUT="$("$BASH_BIN" "$WRITE" --check-repo --worktree "$REPO" 2>/dev/null)"
assert_eq "B4 dirty tree + a refused file -> write_repo_settings_present, never write_tree_dirty" "write_repo_settings_present" \
  "$(printf '%s' "$B4_OUT" | jq -r .repo_check)"
assert_eq "B4 the caller's edits are untouched" "caller edit:new" "$(cat "$REPO/src.txt"):$(cat "$REPO/untracked.txt")"
reset_repo

echo ""
echo "==== M: mutation controls (each must turn its own leg red) ===="
# mutant <name> <awk program> <leg...> — a scratch copy of write-run.sh; gated.
mutant() {
  local name="$1" prog="$2" d="$TMP/mut-$1" leg; shift 2
  mkdir -p "$d"
  awk "$prog" "$WRITE" > "$d/write-run.sh"
  if [ ! -s "$d/write-run.sh" ] || cmp -s "$d/write-run.sh" "$WRITE" || ! bash -n "$d/write-run.sh" 2>/dev/null; then
    no "MUTATION CONTROL $name: mutant is empty, identical or does not parse — control inconclusive"; return 0
  fi
  for leg in "$@"; do
    if "leg_$leg" "$WRITE" && ! "leg_$leg" "$d/write-run.sh"; then
      ok "MUTATION CONTROL $name: leg $leg is red against the mutant"
    else
      no "MUTATION CONTROL $name: leg $leg still passes against the mutant (or fails on the real script)"
    fi
  done
}
mutant accept-rule-replaced-by-existence \
  '{ print } /^settings_local_is_label_only\(\) \{/ { print "  return 1" }' hook_ok
mutant env-only-clause-dropped \
  'index($0, "and (.env | keys == [\"OTEL_RESOURCE_ATTRIBUTES\"])") { next } { print }' extra_env
mutant top-level-env-only-clause-dropped \
  'index($0, "and (keys == [\"env\"])") { next } { print }' permissions hooks
mutant parse-failure-accepted \
  '/^settings_local_is_label_only\(\) \{/ { inf = 1 } inf && /^    \*\) return 1 ;;/ { sub(/return 1/, "return 0"); inf = 0 } { print }' unparsable

echo ""
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] && exit 0 || exit 1
