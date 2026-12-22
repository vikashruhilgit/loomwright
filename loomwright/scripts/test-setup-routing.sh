#!/usr/bin/env bash
# test-setup-routing.sh — self-test for setup-routing.sh, the `/setup providers` writer
# (status / apply --seat --grant --grant-write --on-unavailable / remove over
# <repo>/.supervisor/config.json `.routing` and the user-scope egress.json `repos.<slug>.providers`
# and `repos.<slug>.write_grants`).
#
# Runs against the REAL engine and the REAL resolvers it calls, in mktemp -d fixtures only, with HOME
# relocated (the real operator's egress.json is never read or written). The provider probe it asks
# (`setup-providers.sh check`) is pointed at a temp providers dir (LOOMWRIGHT_PROVIDERS_DIR) holding
# stub table files named after three REAL table entries (read from adapters/providers/, never
# restated here) and stub CLIs first on PATH, so each verdict is deterministic and nothing reaches a
# vendor: one read-only-usable, one write-seat-usable, one not usable. The fixture repo is a git repo
# with a pinned fake `origin` URL, so its slug is fixed whatever the host's remotes are.
#
# Cases (each a function over an engine path, so the mutation controls re-run the same check):
#   c_usage             missing / unknown subcommand, a flag on the wrong subcommand, apply or revoke
#                       with no work, an empty value ⇒ exit 2; a value of the wrong shape ⇒ REFUSED
#                       (invalid_route / invalid_on_unavailable), exit 0; nothing written
#   c_status_json       status --json ⇒ one object: grants, write grants, the raw routing cell and every
#                       seat's resolution (17 rows, read then write), nothing written
#   c_revoke_seat       revoke --seat ⇒ only that seat's cell deleted, emptied `.seats` / `.routing`
#                       deleted, on_unavailable kept, backup equal to the pre-write file, again a no-op
#   c_usage_sync        the one-line usage a usage error prints names every flag the --help USAGE block names
#   c_seats             apply/revoke --seats a,b,c ⇒ every listed seat in one write and ONE provider
#                       check (each smoke once); an empty item or one bad item REFUSES the whole list
#   c_revoke_grant      revoke --grant ⇒ the provider leaves `providers` AND every write-grant list;
#                       --grant-write ⇒ one seat's list only; other repos and keys kept; no-op again
#   c_status_default    status with no config ⇒ `.routing: absent`, no grants, every seat Claude
#                       (source default), nothing written (AC16)
#   c_status_routed     a routed seat shows provider_not_granted until a grant exists, then the
#                       provider; status writes nothing (AC16)
#   c_verdict_readonly  a `usable for read-only seats` provider is accepted (AC17)
#   c_verdict_write     a `usable for write seats` provider (its permission probe refused the
#                       write) is accepted (AC17)
#   c_verdict_refused   a not-usable provider and an unprobed name are REFUSED for --seat and --grant,
#                       nothing written; `claude` needs no probe for a seat and is refused as a grant
#   c_refuse_names      unknown seat / bad provider / bad model ⇒ REFUSED, nothing written
#   c_create            apply --seat with no config ⇒ created; NO egress file is written (a seat
#                       write never grants) (AC17)
#   c_merge             apply over a config with other keys ⇒ one backup equal to the pre-write file,
#                       every other key and seat preserved
#   c_idempotent        a second identical apply ⇒ no-op, byte-identical file, no new backup
#   c_array             the same seat repeated ⇒ an ordered preference list
#   c_on_unavailable    --on-unavailable strict ⇒ written
#   c_grant             apply --grant ⇒ egress.json created / merged (other repos and keys kept),
#                       backup equal to the pre-write file, idempotent, appends without reordering
#   c_remove            remove ⇒ only `.routing` and this repo's `providers` deleted (jq -S diff of
#                       the rest), backups equal to the pre-write files; a second remove is a no-op (AC18)
#   c_malformed         unparseable / two-document / non-object-routing config or egress ⇒ ABORTED,
#                       byte-identical, no backup
#   c_symlink           a symlinked config.json or egress.json ⇒ ABORTED (symlink); link and target kept
#   c_outside           (a) `.supervisor -> <outside>` (absolute link) ⇒ apply --seat and remove ABORT
#                       (path_outside_repo); the outside folder is byte-identical (listing + cksum), holds
#                       no backup and no temp file, with an existing outside config.json and with none;
#                       the user-scope grant (leaf-only check) is still written in the same call
#   c_inside_link       (b) `.supervisor -> ./real-supervisor` inside the repo ⇒ apply and remove still write
#   c_ancestor_link     (c) a repo reached through a symlinked ancestor ⇒ apply and remove still write
#   c_no_slug           a non-git directory ⇒ grant REFUSED (no_repo_slug); routing still works
#   c_write_refused     a write seat (--seat or --grant-write) with a read-only-usable provider ⇒
#                       REFUSED (provider_not_write_usable), nothing written to either target; a
#                       non-write-seat id, claude, a model suffix or an unprobed name is refused too
#   c_write_seat        --seat <write-seat>=<write-usable> ⇒ written; NO write grant (or grant) written
#   c_write_blocked     a repo whose root local settings file holds a `permissions` key ⇒ --seat
#                       <write-seat> and --grant-write are REFUSED (write_blocked_here) naming
#                       write-run.sh's write_status and notes, nothing written; a read seat and
#                       --grant still apply there; the label-only file (env.OTEL_RESOURCE_ATTRIBUTES
#                       only) is ok, so the write seat applies; a non-git dir refuses a write seat
#   c_write_noanswer    write-run.sh --check-repo printing nothing, or write-run.sh missing (a scratch
#                       copy of the scripts dir) ⇒ --seat <write-seat> REFUSED (write_blocked_here)
#                       — not checked: …, nothing written
#   c_grant_write       --grant-write ⇒ only `repos.<slug>.write_grants.<seat>` written (created /
#                       merged, other keys kept, backup equal to the pre-write file, idempotent,
#                       appends without reordering); never a seat, never `.providers`
#   c_remove_write      remove ⇒ this repo's `write_grants` deleted too, other repos' kept
#   c_status_write      status shows the write grants and one line per write seat; a routed write seat
#                       reads write_not_granted until its write grant exists; one call carrying
#                       --seat, --grant and --grant-write writes all three targets
#   c_mode              a write keeps the target's mode (a 0600 egress.json stays 0600, a 0640 config
#                       stays 0640) and a new egress.json is created 0600 under umask 022
#   c_reuse             apply after a passing full `setup-providers.sh check` runs `check --reuse`:
#                       the write-seat provider gets no smoke and no permission probe, and one
#                       `apply verdict: reused — …` line names it, the time, age, version and window;
#                       with no recorded verdict it is probed and no reuse line is printed
#   c_refuse_downgrade  provider_not_write_usable / provider_not_usable REFUSED lines keep their text
#                       and end with the check's `Downgraded: <column> — <raw reason>.`
# Every run points LOOMWRIGHT_PROVIDER_VERDICT_CACHE under the temp dir; the stubs log their
# permission probes (`<cli> perm`) to SMOKE_LOG beside their smokes.
# Mutation controls (gated: non-empty + differs + bash -n, on a scratch copy beside copies of the
# resolvers and of contained-path-lib.sh, which the engine loads from its own directory):
# `del(.routing)` → `del(.)` (c_remove must fail), the usable-verdict gate removed (c_verdict_refused
# must fail), the already-configured early exit deleted (c_idempotent must fail), the containment call
# neutralized (`cpl_check_write` → `true`; c_outside must fail), the write-seat gate widened to accept
# `usable for read-only seats` (c_write_refused must fail), the `--check-repo` refusal branch removed
# (c_write_blocked must fail), the probe asked without `--reuse` (c_reuse must fail), and the
# downgrade suffix removed from either REFUSED line (c_refuse_downgrade must fail).
# Exit 0 = all pass, 1 = any failure, 2 = fixture setup broken.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENGINE="$HERE/setup-routing.sh"
RPDIR="$HERE/adapters/providers"

pass=0; fail=0
ok() { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
no() { fail=$((fail+1)); printf '  FAIL %s\n' "$1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; return 0; }
setup_fail() { printf '  SETUP BROKEN: %s\n' "$1" >&2; exit 2; }
has() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }

[ -f "$ENGINE" ] || setup_fail "setup-routing.sh not found at $ENGINE"
for f in resolve-routing.sh resolve-egress-config.sh setup-providers.sh contained-path-lib.sh; do
  [ -f "$HERE/$f" ] || setup_fail "$f not found beside the engine"
done
command -v jq >/dev/null 2>&1 && printf '{}' | jq -e . >/dev/null 2>&1 || setup_fail "a working jq is required"

T="$(mktemp -d)" || setup_fail "mktemp -d failed"
trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"
mkdir -p "$T/home" "$T/bin" "$T/providers" || setup_fail "mkdir"
export HOME="$T/home"
export PATH="$T/bin:$PATH"
export LOOMWRIGHT_PROVIDERS_DIR="$T/providers"
export LOOMWRIGHT_PROVIDER_SMOKE_TIMEOUT=20 LOOMWRIGHT_PROVIDER_QUICK_TIMEOUT=10
# The probe's verdict cache, under this run's temp dir (never the relocated HOME); a case that must
# not reuse an earlier case's verdict points the variable at its own fresh path.
export LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$T/verdicts.tsv"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GIT_TERMINAL_PROMPT=0
EGRESS="$HOME/.claude/loomwright/egress.json"

# Three REAL provider names (never claude, never a test-only teststub file) — read, not restated.
names=""
for f in "$RPDIR"/provider-*.sh; do
  [ -f "$f" ] || continue
  n="${f##*/provider-}"; n="${n%.sh}"
  case "$n" in claude|teststub*|""|*[!A-Za-z0-9_-]*) continue ;; esac
  names="$names $n"
done
# shellcheck disable=SC2086
set -- $names
[ $# -ge 3 ] || setup_fail "need three non-claude provider-<name>.sh files in $RPDIR (have: ${names:-none})"
P_RO="$1"; P_WR="$2"; P_NO="$3"
P_UNPROBED="no-such-provider-zz"

# SMOKE_LOG — the one file every stub appends its smoke to while it exists; a case creates it to count smokes.
SMOKE_LOG="$T/smokes.log"
# make_stub <cli> <smoke: pass|garbage> <help-text> — a fake provider CLI on PATH.
make_stub() {
  {
    printf '#!/usr/bin/env bash\nSMOKE=%q\nHELP_TEXT=%q\nSMOKE_LOG=%q\n' "$2" "$3" "$SMOKE_LOG"
    cat <<'STUB'
case "${1:-}" in
  --version) printf '1.0.0\n'; exit 0 ;;
  --help)    printf '%s\n' "$HELP_TEXT"; exit 0 ;;
  --perm-probe) [ ! -f "$SMOKE_LOG" ] || printf '%s perm\n' "${0##*/}" >> "$SMOKE_LOG"
                printf '%s\n' '{"result":"I was not permitted to write the file."}'; exit 0 ;;
  -p)        [ ! -f "$SMOKE_LOG" ] || printf '%s\n' "${0##*/}" >> "$SMOKE_LOG" ;;  # logged only while a case keeps the file
  *)         exit 2 ;;
esac
case "$SMOKE" in
  pass)    printf '%s\n' '{"result":"{\"probe\":\"loomwright-ok\"}"}' ;;
  garbage) printf 'this is not json {{{\n' ;;
esac
exit 0
STUB
  } > "$T/bin/$1"
  chmod +x "$T/bin/$1"
}

# write_provider <name> <pin-flags> — a TEST-ONLY probe-entry table file under the temp providers dir.
write_provider() {
  {
    printf '#!/usr/bin/env bash\nPROVIDER_CLI_NAME=%q\n' "lwstub-$1"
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
PROBE_AUTH_ARGV=()
PROBE_AUTH_NOT_LOGGED_IN_RE='NOT-LOGGED-IN'
PROBE_HELP_ARGV=("--help")
probe_smoke_argv() { PROBE_ARGV=("-p" "$PROBE_PROMPT"); }
probe_perm_argv() { PROBE_ARGV=("--perm-probe" "$PROBE_PROMPT"); }
PROBE_BROWSER=no
P
    printf 'PROBE_PERM_PIN_FLAGS=%q\nPROBE_INSTALL_HINT=x\nPROBE_LOGIN_HINT=y\n' "$2"
  } > "$T/providers/provider-$1.sh"
}

write_provider "$P_RO" none
write_provider "$P_WR" "--allow --deny"
write_provider "$P_NO" none
make_stub "lwstub-$P_RO" pass "usage"
make_stub "lwstub-$P_WR" pass "usage --allow --deny"
make_stub "lwstub-$P_NO" garbage "usage"
# The REAL resolver (resolve-routing.sh) decides installed-ness from the real table file's CLI name,
# so put a harmless stub under that name first on PATH: a granted route then resolves to the provider.
for p in "$P_RO" "$P_WR"; do
  cli="$( . "$RPDIR/provider-$p.sh" >/dev/null 2>&1; printf '%s' "${PROVIDER_CLI_NAME:-}" )"
  [ -n "$cli" ] || setup_fail "provider-$p.sh declares no PROVIDER_CLI_NAME"
  make_stub "$cli" pass "usage"
done

# fresh <name> — a new git repo at $T/<name> with a pinned origin (slug example/<name>) and a clean HOME.
fresh() {
  rm -rf "${T:?}/$1" "$HOME/.claude"
  git init -q "$T/$1" >/dev/null 2>&1 || setup_fail "git init $1"
  git -C "$T/$1" remote add origin "https://github.com/example/$1.git" || setup_fail "remote add $1"
  printf '%s' "$T/$1"
}
slug_of() { printf 'example/%s' "$1"; }

# run <engine> <repo> <args...> -> $out / $rc
run() { local e="$1" r="$2"; shift 2; out="$(bash "$e" "$@" --repo "$r" 2>&1)"; rc=$?; }
nbackups() { ls -1 "$1".backup.* 2>/dev/null | wc -l | tr -d ' '; }
cfg() { printf '%s' "$1/.supervisor/config.json"; }
first_backup() { ls -1 "$1".backup.* 2>/dev/null | head -1; }
seed_cfg() {
  mkdir -p "$1/.supervisor"
  cat > "$(cfg "$1")" <<'JSONEOF'
{
  "voter_provider": "codex",
  "auto_review": false,
  "nested": { "a": [1, 2, {"b": null}], "s": "x" },
  "webhook_url": "https://hooks.example.invalid/x"
}
JSONEOF
}
seed_egress() { # seed_egress <slug> — other repos, other keys, and a pre-existing grant for <slug>
  mkdir -p "$(dirname "$EGRESS")"
  jq -n --arg s "$1" '{schema_version: 1, extra: {k: [1, 2]},
    repos: {($s): {telemetry: "always_allow", telemetry_repo: "o/r", providers: ["zeta"]},
            "other/repo": {telemetry: "no", providers: ["keepme"]}}}' > "$EGRESS"
}
untouched() { # untouched <file> <snapshot> — same bytes, no backup sibling
  cmp -s "$1" "$2" && [ "$(nbackups "$1")" = "0" ]
}
untouched_since() { # untouched_since <file> <snapshot> <n> — same bytes, still exactly <n> backups
  cmp -s "$1" "$2" && [ "$(nbackups "$1")" = "$3" ]
}

c_usage() {
  local e="$1" r; r="$(fresh us)"
  out="$(bash "$e" 2>&1)"; [ $? -eq 2 ] || { echo "no subcommand: not exit 2"; return 1; }
  out="$(bash "$e" frob --repo "$r" 2>&1)"; [ $? -eq 2 ] || { echo "unknown subcommand: not exit 2"; return 1; }
  out="$(bash "$e" status --seat "x=y" --repo "$r" 2>&1)"; [ $? -eq 2 ] || { echo "--seat on status: not exit 2"; return 1; }
  out="$(bash "$e" remove --grant x --repo "$r" 2>&1)"; [ $? -eq 2 ] || { echo "--grant on remove: not exit 2"; return 1; }
  out="$(bash "$e" apply --repo "$r" 2>&1)"; [ $? -eq 2 ] || { echo "empty apply: not exit 2"; return 1; }
  # A value of the wrong shape is that value's REFUSAL (exit 0, nothing written), not a usage error: a
  # host passes one owner-chosen value per cockpit action.
  out="$(bash "$e" apply --seat nopair --repo "$r" 2>&1)"; [ $? -eq 0 ] && has "$out" "REFUSED (invalid_route)" || { echo "--seat without =: $out"; return 1; }
  out="$(bash "$e" apply --on-unavailable maybe --repo "$r" 2>&1)"; [ $? -eq 0 ] && has "$out" "REFUSED (invalid_on_unavailable)" || { echo "bad --on-unavailable: $out"; return 1; }
  out="$(bash "$e" apply --seat "" --repo "$r" 2>&1)"; [ $? -eq 2 ] || { echo "empty --seat: not exit 2"; return 1; }
  out="$(bash "$e" revoke --repo "$r" 2>&1)"; [ $? -eq 2 ] || { echo "empty revoke: not exit 2"; return 1; }
  out="$(bash "$e" revoke --on-unavailable strict --repo "$r" 2>&1)"; [ $? -eq 2 ] || { echo "--on-unavailable on revoke: not exit 2"; return 1; }
  out="$(bash "$e" apply --json --repo "$r" 2>&1)"; [ $? -eq 2 ] || { echo "--json on apply: not exit 2"; return 1; }
  out="$(bash "$e" apply --grant --repo "$r" 2>&1)"; [ $? -eq 2 ] || { echo "--grant without value: not exit 2"; return 1; }
  out="$(bash "$e" remove --grant-write worker=x --repo "$r" 2>&1)"; [ $? -eq 2 ] || { echo "--grant-write on remove: not exit 2"; return 1; }
  out="$(bash "$e" apply --grant-write nopair --repo "$r" 2>&1)"; [ $? -eq 0 ] && has "$out" "REFUSED (invalid_route)" || { echo "--grant-write without =: $out"; return 1; }
  out="$(bash "$e" revoke --grant-write nopair --repo "$r" 2>&1)"; [ $? -eq 0 ] && has "$out" "REFUSED (invalid_route)" || { echo "revoke --grant-write without =: $out"; return 1; }
  out="$(bash "$e" status --repo "$T/does-not-exist" 2>&1)"; [ $? -eq 2 ] || { echo "bad --repo: not exit 2"; return 1; }
  [ ! -e "$(cfg "$r")" ] && [ ! -e "$EGRESS" ] || { echo "a usage error wrote something"; return 1; }
}

c_status_default() {
  local e="$1" r; r="$(fresh sd)"
  run "$e" "$r" status
  [ "$rc" -eq 0 ] && has "$out" "config .routing: absent (no config.json)" && has "$out" "grants (user scope, this repo): (none)" \
    && has "$out" "repo slug: $(slug_of sd)" || { echo "rc=$rc out=$out"; return 1; }
  has "$out" "heal_voter: provider=claude model= source=default reason=" || { echo "heal_voter line missing: $out"; return 1; }
  has "$out" "provider=$P_RO" && { echo "a seat resolved to a non-Claude provider: $out"; return 1; }
  [ ! -e "$(cfg "$r")" ] && [ ! -d "$r/.supervisor" ] && [ ! -e "$EGRESS" ] || { echo "status wrote something"; return 1; }
}

c_status_routed() {
  local e="$1" r; r="$(fresh sr)"
  run "$e" "$r" apply --seat "heal_voter=$P_RO:modelx"
  run "$e" "$r" status
  has "$out" "heal_voter: provider=claude model= source=config reason=provider_not_granted" || { echo "ungranted: $out"; return 1; }
  has "$out" "requested by this repo's config (informational — nothing grants from it): $P_RO" || { echo "requested line: $out"; return 1; }
  run "$e" "$r" apply --grant "$P_RO"
  run "$e" "$r" status
  has "$out" "grants (user scope, this repo): $P_RO" && has "$out" "heal_voter: provider=$P_RO model=modelx source=config reason=" \
    || { echo "granted: $out"; return 1; }
}

c_verdict_readonly() {
  local e="$1" r; r="$(fresh vr)"
  run "$e" "$r" apply --seat "refute=$P_RO"
  [ "$rc" -eq 0 ] && has "$out" "apply routing: applied (created" && [ "$(jq -r '.routing.seats.refute' "$(cfg "$r")")" = "$P_RO" ] \
    || { echo "seat: rc=$rc out=$out"; return 1; }
  run "$e" "$r" apply --grant "$P_RO"
  has "$out" "apply grant: applied (created" && jq -e --arg s "$(slug_of vr)" --arg p "$P_RO" '.repos[$s].providers == [$p]' "$EGRESS" >/dev/null \
    || { echo "grant: out=$out"; return 1; }
}

c_verdict_write() {
  local e="$1" r row; r="$(fresh vw)"
  # The fixture really is a write-seat provider (its permission probe was refused), so this case
  # is not satisfied by a read-only verdict.
  row="$(bash "$(dirname "$e")/setup-providers.sh" check 2>/dev/null | grep -F "$P_WR (lwstub-$P_WR): ")"
  case "$row" in *" => usable for write seats") ;; *) echo "check row for $P_WR is not write seats: $row"; return 1 ;; esac
  run "$e" "$r" apply --seat "refute=$P_WR" --grant "$P_WR"
  [ "$rc" -eq 0 ] && has "$out" "apply routing: applied (created" && has "$out" "apply grant: applied (created" \
    && [ "$(jq -r '.routing.seats.refute' "$(cfg "$r")")" = "$P_WR" ] \
    && jq -e --arg s "$(slug_of vw)" --arg p "$P_WR" '.repos[$s].providers == [$p]' "$EGRESS" >/dev/null \
    || { echo "rc=$rc out=$out"; return 1; }
}

c_verdict_refused() {
  local e="$1" r p flag; r="$(fresh vf)"; seed_cfg "$r"; cp "$(cfg "$r")" "$T/vf.cfg"
  seed_egress "$(slug_of vf)"; cp "$EGRESS" "$T/vf.egress"
  for flag in --seat --grant; do
    for p in "$P_NO" "$P_UNPROBED"; do
      if [ "$flag" = --seat ]; then run "$e" "$r" apply --seat "refute=$p"; else run "$e" "$r" apply --grant "$p"; fi
      [ "$rc" -eq 0 ] && has "$out" "apply: REFUSED (provider_not_" || { echo "$flag $p: rc=$rc out=$out"; return 1; }
    done
  done
  run "$e" "$r" apply --seat "refute=$P_NO"
  has "$out" "provider_not_usable" && has "$out" "not usable" || { echo "verdict not relayed: $out"; return 1; }
  run "$e" "$r" apply --seat "refute=$P_UNPROBED"
  has "$out" "provider_not_probed" || { echo "unprobed: $out"; return 1; }
  # a refused provider anywhere in the call refuses the WHOLE call: the good seat is not written either
  run "$e" "$r" apply --seat "refute=$P_RO" --grant "$P_NO"
  has "$out" "apply: REFUSED (provider_not_usable)" || { echo "mixed: $out"; return 1; }
  untouched "$(cfg "$r")" "$T/vf.cfg" && untouched "$EGRESS" "$T/vf.egress" || { echo "a refusal wrote something"; return 1; }
  # claude: a seat value needs no probe; as a grant it is refused
  run "$e" "$r" apply --grant claude
  has "$out" "REFUSED (claude_needs_no_grant)" || { echo "claude grant: $out"; return 1; }
  untouched "$EGRESS" "$T/vf.egress" || { echo "claude grant wrote"; return 1; }
  run "$e" "$r" apply --seat "refute=claude"
  has "$out" "apply routing: applied" && [ "$(jq -r '.routing.seats.refute' "$(cfg "$r")")" = "claude" ] || { echo "claude seat: $out"; return 1; }
}

c_refuse_names() {
  local e="$1" r; r="$(fresh rn)"; seed_cfg "$r"; cp "$(cfg "$r")" "$T/rn.cfg"
  run "$e" "$r" apply --seat "supervisor=$P_RO"
  has "$out" "REFUSED (unknown_seat)" || { echo "supervisor: $out"; return 1; }
  run "$e" "$r" apply --seat "Bad-Seat=$P_RO"
  has "$out" "REFUSED (unknown_seat)" || { echo "Bad-Seat: $out"; return 1; }
  run "$e" "$r" apply --seat 'refute=bad name'
  has "$out" "REFUSED (invalid_provider_name)" || { echo "bad provider: $out"; return 1; }
  run "$e" "$r" apply --seat "refute=$P_RO:bad model"
  has "$out" "REFUSED (invalid_model)" || { echo "bad model: $out"; return 1; }
  run "$e" "$r" apply --grant 'bad/name'
  has "$out" "REFUSED (invalid_provider_name)" || { echo "bad grant: $out"; return 1; }
  untouched "$(cfg "$r")" "$T/rn.cfg" && [ ! -e "$EGRESS" ] || { echo "a refusal wrote something"; return 1; }
}

c_create() {
  local e="$1" r; r="$(fresh cr)"
  run "$e" "$r" apply --seat "heal_voter=$P_RO:m1" --seat "refute=$P_RO"
  [ "$rc" -eq 0 ] && has "$out" "apply routing: applied (created" && has "$out" "verify:" || { echo "rc=$rc out=$out"; return 1; }
  [ "$(jq -r '.routing.seats.heal_voter' "$(cfg "$r")")" = "$P_RO:m1" ] && [ "$(jq -r '.routing.seats.refute' "$(cfg "$r")")" = "$P_RO" ] \
    || { echo "seats not written: $(cat "$(cfg "$r")")"; return 1; }
  jq -e '.routing | has("default") | not' "$(cfg "$r")" >/dev/null || { echo "a routing.default was written"; return 1; }
  # a seat write is a REQUEST: it never writes the user-scope grant
  [ ! -e "$EGRESS" ] || { echo "a seat write created the user-scope file"; return 1; }
}

c_merge() {
  local e="$1" r c; r="$(fresh mg)"; seed_cfg "$r"; c="$(cfg "$r")"
  jq '.routing = {on_unavailable: "strict", seats: {plan_reviewer: "claude"}}' "$c" > "$c.t" && mv "$c.t" "$c"
  cp "$c" "$T/mg.before"
  run "$e" "$r" apply --seat "refute=$P_RO"
  [ "$rc" -eq 0 ] && has "$out" "apply routing: applied" && has "$out" "backup: " || { echo "rc=$rc out=$out"; return 1; }
  [ "$(nbackups "$c")" = "1" ] && cmp -s "$T/mg.before" "$(first_backup "$c")" || { echo "want exactly 1 backup equal to the pre-write file"; return 1; }
  [ "$(jq -S 'del(.routing.seats.refute)' "$c")" = "$(jq -S . "$T/mg.before")" ] || { echo "another key or seat changed: $(cat "$c")"; return 1; }
  [ "$(jq -r '.routing.seats.refute' "$c")" = "$P_RO" ] || { echo "seat not written"; return 1; }
}

c_idempotent() {
  local e="$1" r c n; r="$(fresh id)"; seed_cfg "$r"; c="$(cfg "$r")"
  bash "$e" apply --seat "refute=$P_RO" --grant "$P_RO" --repo "$r" >/dev/null 2>&1
  cp "$c" "$T/id.cfg"; cp "$EGRESS" "$T/id.egress"; n="$(nbackups "$c")"
  run "$e" "$r" apply --seat "refute=$P_RO" --grant "$P_RO"
  [ "$rc" -eq 0 ] && has "$out" "apply routing: no-op — already configured" && has "$out" "apply grant: no-op — already granted" \
    || { echo "second apply: rc=$rc out=$out"; return 1; }
  cmp -s "$c" "$T/id.cfg" && cmp -s "$EGRESS" "$T/id.egress" || { echo "a file changed on the second apply"; return 1; }
  [ "$(nbackups "$c")" = "$n" ] && [ "$(nbackups "$EGRESS")" = "0" ] || { echo "a new backup was made"; return 1; }
}

c_array() {
  local e="$1" r c; r="$(fresh ar)"; c="$(cfg "$r")"
  run "$e" "$r" apply --seat "refute=$P_RO:a" --seat "refute=$P_WR" --seat "refute=$P_RO:a"
  [ "$rc" -eq 0 ] && jq -e --arg a "$P_RO:a" --arg b "$P_WR" '.routing.seats.refute == [$a, $b]' "$c" >/dev/null \
    || { echo "rc=$rc out=$out cfg=$(cat "$c" 2>/dev/null)"; return 1; }
}

c_on_unavailable() {
  local e="$1" r c; r="$(fresh ou)"; seed_cfg "$r"; c="$(cfg "$r")"
  run "$e" "$r" apply --on-unavailable strict
  [ "$rc" -eq 0 ] && has "$out" "apply routing: applied" && [ "$(jq -r '.routing.on_unavailable' "$c")" = "strict" ] \
    && jq -e '.routing | has("seats") | not' "$c" >/dev/null || { echo "rc=$rc out=$out cfg=$(cat "$c")"; return 1; }
}

c_grant() {
  local e="$1" r c s; r="$(fresh gr)"; s="$(slug_of gr)"
  seed_egress "$s"; cp "$EGRESS" "$T/gr.before"
  run "$e" "$r" apply --grant "$P_RO" --grant "$P_WR"
  [ "$rc" -eq 0 ] && has "$out" "apply grant: applied" && has "$out" "backup: " || { echo "rc=$rc out=$out"; return 1; }
  [ "$(nbackups "$EGRESS")" = "1" ] && cmp -s "$T/gr.before" "$(first_backup "$EGRESS")" || { echo "want exactly 1 backup equal to the pre-write file"; return 1; }
  # appended after the existing grant, existing order kept; everything else untouched
  jq -e --arg s "$s" --arg a "$P_RO" --arg b "$P_WR" '.repos[$s].providers[0] == "zeta" and (.repos[$s].providers | sort) == (["zeta", $a, $b] | sort)' "$EGRESS" >/dev/null \
    || { echo "providers wrong: $(cat "$EGRESS")"; return 1; }
  [ "$(jq -S --arg s "$s" 'del(.repos[$s].providers)' "$EGRESS")" = "$(jq -S --arg s "$s" 'del(.repos[$s].providers)' "$T/gr.before")" ] \
    || { echo "another key changed: $(cat "$EGRESS")"; return 1; }
  # the resolver every run uses agrees
  c="$( cd "$r" && bash "$HERE/resolve-egress-config.sh" | sed -n 's/^PROVIDER_GRANTS=//p' )"
  has ",$c," ",$P_RO," && has ",$c," ",$P_WR," || { echo "resolver PROVIDER_GRANTS=$c"; return 1; }
  # a grant never writes the repo config
  [ ! -e "$(cfg "$r")" ] || { echo "a grant wrote the repo config"; return 1; }
}

c_remove() {
  local e="$1" r c s; r="$(fresh rv)"; s="$(slug_of rv)"; seed_cfg "$r"; c="$(cfg "$r")"
  seed_egress "$s"
  bash "$e" apply --seat "refute=$P_RO" --grant "$P_RO" --repo "$r" >/dev/null 2>&1
  rm -f "$c".backup.* "$EGRESS".backup.*
  cp "$c" "$T/rv.cfg"; cp "$EGRESS" "$T/rv.egress"
  run "$e" "$r" remove
  [ "$rc" -eq 0 ] && has "$out" "remove routing: removed" && has "$out" "remove grant: removed" || { echo "remove: rc=$rc out=$out"; return 1; }
  jq -e 'has("routing") | not' "$c" >/dev/null || { echo ".routing still present"; return 1; }
  [ "$(jq -S . "$c")" = "$(jq -S 'del(.routing)' "$T/rv.cfg")" ] || { echo "another config key changed: $(cat "$c")"; return 1; }
  jq -e --arg s "$s" '.repos[$s] | has("providers") | not' "$EGRESS" >/dev/null || { echo "providers grant still present"; return 1; }
  [ "$(jq -S . "$EGRESS")" = "$(jq -S --arg s "$s" 'del(.repos[$s].providers)' "$T/rv.egress")" ] || { echo "another egress key changed: $(cat "$EGRESS")"; return 1; }
  jq -e '.repos["other/repo"].providers == ["keepme"] and .extra.k == [1, 2]' "$EGRESS" >/dev/null || { echo "another repo's grant or key was lost"; return 1; }
  [ "$(nbackups "$c")" = "1" ] && cmp -s "$T/rv.cfg" "$(first_backup "$c")" || { echo "config backup missing or differs"; return 1; }
  [ "$(nbackups "$EGRESS")" = "1" ] && cmp -s "$T/rv.egress" "$(first_backup "$EGRESS")" || { echo "egress backup missing or differs"; return 1; }
  cp "$c" "$T/rv.cfg2"; cp "$EGRESS" "$T/rv.egress2"
  run "$e" "$r" remove
  has "$out" "remove routing: no-op" && has "$out" "remove grant: no-op" && cmp -s "$c" "$T/rv.cfg2" && cmp -s "$EGRESS" "$T/rv.egress2" \
    && [ "$(nbackups "$c")" = "1" ] && [ "$(nbackups "$EGRESS")" = "1" ] || { echo "second remove: $out"; return 1; }
  # nothing to remove at all: no files, still a no-op
  r="$(fresh rv2)"
  run "$e" "$r" remove
  has "$out" "remove routing: no-op" && has "$out" "remove grant: no-op" && [ ! -e "$(cfg "$r")" ] && [ ! -e "$EGRESS" ] || { echo "empty remove: $out"; return 1; }
}

c_malformed() {
  local e="$1" r c body sub
  for body in '{"a": 1' '{} {}' '[1, 2]'; do
    r="$(fresh mf)"; mkdir -p "$r/.supervisor"; c="$(cfg "$r")"; printf '%s\n' "$body" > "$c"; cp "$c" "$T/mf.cfg"
    mkdir -p "$(dirname "$EGRESS")"; printf '%s\n' "$body" > "$EGRESS"; cp "$EGRESS" "$T/mf.egress"
    for sub in "apply --seat refute=$P_RO" "apply --grant $P_RO" remove "revoke --seat refute" "revoke --grant $P_RO" "revoke --grant-write worker=$P_RO"; do
      # shellcheck disable=SC2086
      run "$e" "$r" $sub
      [ "$rc" -eq 0 ] && has "$out" "ABORTED (" || { echo "[$body] $sub: rc=$rc out=$out"; return 1; }
      untouched "$c" "$T/mf.cfg" && untouched "$EGRESS" "$T/mf.egress" || { echo "[$body] $sub wrote something"; return 1; }
    done
  done
  # well-formed JSON of the wrong shape
  r="$(fresh ms)"; mkdir -p "$r/.supervisor"; c="$(cfg "$r")"; printf '{"routing": [1]}\n' > "$c"; cp "$c" "$T/ms.cfg"
  for sub in "apply --seat refute=$P_RO" "revoke --seat refute"; do
    # shellcheck disable=SC2086
    run "$e" "$r" $sub
    has "$out" "ABORTED (routing_unexpected_shape)" && untouched "$c" "$T/ms.cfg" || { echo "routing array, $sub: $out"; return 1; }
  done
  mkdir -p "$(dirname "$EGRESS")"; printf '{"repos": {"%s": {"providers": "x"}}}\n' "$(slug_of ms)" > "$EGRESS"; cp "$EGRESS" "$T/ms.egress"
  for sub in "apply --grant $P_RO" "revoke --grant $P_RO" "revoke --grant-write worker=$P_RO"; do
    # shellcheck disable=SC2086
    run "$e" "$r" $sub
    has "$out" "ABORTED (egress_unexpected_shape)" && untouched "$EGRESS" "$T/ms.egress" || { echo "providers string, $sub: $out"; return 1; }
  done
}

c_symlink() {
  local e="$1" r c sub; r="$(fresh sl)"; mkdir -p "$r/.supervisor"; c="$(cfg "$r")"
  printf '{"k": 1}\n' > "$T/sl.target"; cp "$T/sl.target" "$T/sl.snap"; ln -s "$T/sl.target" "$c"
  mkdir -p "$(dirname "$EGRESS")"; ln -s "$T/sl.target" "$EGRESS"
  for sub in "apply --seat refute=$P_RO" "apply --grant $P_RO" remove "revoke --seat refute" "revoke --grant $P_RO" "revoke --grant-write worker=$P_RO"; do
    # shellcheck disable=SC2086
    run "$e" "$r" $sub
    has "$out" "ABORTED (symlink)" || { echo "$sub: $out"; return 1; }
  done
  [ -L "$c" ] && [ -L "$EGRESS" ] && cmp -s "$T/sl.target" "$T/sl.snap" || { echo "a link or its target changed"; return 1; }
}

# dsnap <dir> — a stable fingerprint of a directory: every path plus a cksum of every file.
dsnap() { (cd "$1" && { find . | env LC_ALL=C sort; find . -type f -exec cksum {} + 2>/dev/null | env LC_ALL=C sort; }); }

# c_outside — (a) a committed `.supervisor -> <outside>` must not let apply/remove write, back up or
# stage anything in <outside>. The user-scope grant keeps its own leaf-only check and is unaffected.
c_outside() {
  local e="$1" r o sub before shape
  for shape in with-config no-config; do
    for sub in "apply --seat refute=$P_RO" remove "revoke --seat refute"; do
      r="$(fresh ou)"; o="$T/outside-ou"; rm -rf "$o"; mkdir -p "$o"
      if [ "$shape" = with-config ]; then printf '{"keep":1,"routing":{"seats":{"refute":"claude"}}}\n' > "$o/config.json"; fi
      ln -s "$o" "$r/.supervisor"
      before="$(dsnap "$o")"
      # shellcheck disable=SC2086
      run "$e" "$r" $sub
      [ "$rc" -eq 0 ] && has "$out" "${sub%% *} routing: ABORTED (path_outside_repo)" || { echo "[$shape] $sub: rc=$rc out=$out"; return 1; }
      [ "$(dsnap "$o")" = "$before" ] || { echo "[$shape] $sub changed the outside folder: $(ls -la "$o")"; return 1; }
      [ "$(nbackups "$o/config.json")" = "0" ] || { echo "[$shape] $sub left a backup outside"; return 1; }
      [ -L "$r/.supervisor" ] || { echo "[$shape] $sub replaced the link"; return 1; }
    done
  done
  # the grant (user scope) is written in the same call; only the repo config is refused
  r="$(fresh ou)"; o="$T/outside-ou"; rm -rf "$o"; mkdir -p "$o"; ln -s "$o" "$r/.supervisor"; before="$(dsnap "$o")"
  run "$e" "$r" apply --seat "refute=$P_RO" --grant "$P_RO"
  has "$out" "apply routing: ABORTED (path_outside_repo)" && has "$out" "apply grant: applied (created" \
    && jq -e --arg s "$(slug_of ou)" --arg p "$P_RO" '.repos[$s].providers == [$p]' "$EGRESS" >/dev/null \
    && [ "$(dsnap "$o")" = "$before" ] || { echo "grant call: out=$out"; return 1; }
}

# c_inside_link — (b) a symlinked parent that points INSIDE the repo is not a false refusal.
c_inside_link() {
  local e="$1" r c; r="$(fresh il)"; mkdir -p "$r/real-supervisor"; ln -s ./real-supervisor "$r/.supervisor"
  c="$r/real-supervisor/config.json"; printf '{"keep":1}\n' > "$c"
  run "$e" "$r" apply --seat "refute=$P_RO"
  [ "$rc" -eq 0 ] && has "$out" "apply routing: applied" && [ "$(jq -r '.routing.seats.refute' "$c")" = "$P_RO" ] \
    && [ "$(jq -r .keep "$c")" = "1" ] && [ "$(nbackups "$c")" = "1" ] || { echo "apply: rc=$rc out=$out"; return 1; }
  run "$e" "$r" remove
  has "$out" "remove routing: removed" && jq -e 'has("routing") | not' "$c" >/dev/null || { echo "remove: out=$out"; return 1; }
  rm -f "$c".backup.* "$c"
  run "$e" "$r" apply --seat "refute=$P_RO"
  has "$out" "apply routing: applied (created" && [ "$(jq -r '.routing.seats.refute' "$c")" = "$P_RO" ] || { echo "create: out=$out"; return 1; }
}

# c_ancestor_link — (c) the repo path runs through a symlink ABOVE its root (macOS /tmp style).
c_ancestor_link() {
  local e="$1" r l c; r="$(fresh al)"; l="$T/al-link"
  rm -rf "$T/al-real" "$l"; mkdir -p "$T/al-real"; mv "$r" "$T/al-real/repo"; ln -s "$T/al-real" "$l"
  c="$l/repo/.supervisor/config.json"
  run "$e" "$l/repo" apply --seat "refute=$P_RO"
  [ "$rc" -eq 0 ] && has "$out" "apply routing: applied (created" && [ "$(jq -r '.routing.seats.refute' "$c")" = "$P_RO" ] || { echo "create: rc=$rc out=$out"; return 1; }
  run "$e" "$l/repo" apply --seat "heal_voter=$P_RO"
  has "$out" "apply routing: applied" && [ "$(nbackups "$c")" = "1" ] || { echo "merge: out=$out"; return 1; }
  run "$e" "$l/repo" remove
  has "$out" "remove routing: removed" && jq -e 'has("routing") | not' "$c" >/dev/null || { echo "remove: out=$out"; return 1; }
}

mode_of() { ls -ld "$1" 2>/dev/null | cut -c1-10; }  # portable: no stat flavour

c_mode() {
  local e="$1" r c; r="$(fresh md)"; c="$(cfg "$r")"
  seed_egress "$(slug_of md)"; chmod 600 "$EGRESS"
  run "$e" "$r" apply --grant "$P_RO"
  has "$out" "apply grant: applied" && [ "$(mode_of "$EGRESS")" = "-rw-------" ] || { echo "merged egress: $(mode_of "$EGRESS") $out"; return 1; }
  seed_cfg "$r"; chmod 640 "$c"
  run "$e" "$r" apply --seat "refute=$P_RO"
  has "$out" "apply routing: applied" && [ "$(mode_of "$c")" = "-rw-r-----" ] || { echo "merged config: $(mode_of "$c") $out"; return 1; }
  r="$(fresh mn)"
  out="$(umask 022; bash "$e" apply --grant "$P_RO" --repo "$r" 2>&1)"
  has "$out" "apply grant: applied" && [ "$(mode_of "$EGRESS")" = "-rw-------" ] || { echo "new egress: $(mode_of "$EGRESS") $out"; return 1; }
}

c_no_slug() {
  local e="$1" r="$T/nogit"
  rm -rf "$r" "$HOME/.claude"; mkdir -p "$r"
  run "$e" "$r" apply --grant "$P_RO"
  has "$out" "apply grant: REFUSED (no_repo_slug)" && [ ! -e "$EGRESS" ] || { echo "grant: $out"; return 1; }
  run "$e" "$r" apply --seat "refute=$P_RO"
  has "$out" "apply routing: applied (created" || { echo "routing in a non-git dir: $out"; return 1; }
  run "$e" "$r" remove
  has "$out" "remove grant: REFUSED (no_repo_slug)" && has "$out" "remove routing: removed" || { echo "remove: $out"; return 1; }
  for sub in "revoke --grant $P_RO" "revoke --grant-write worker=$P_RO"; do
    # shellcheck disable=SC2086
    run "$e" "$r" $sub
    has "$out" "revoke grant: REFUSED (no_repo_slug)" && [ ! -e "$EGRESS" ] || { echo "$sub: $out"; return 1; }
  done
}

# c_write_refused — config-time eligibility: a write seat takes only `usable for write seats`.
c_write_refused() {
  local e="$1" r; r="$(fresh wf)"; seed_cfg "$r"; cp "$(cfg "$r")" "$T/wf.cfg"
  seed_egress "$(slug_of wf)"; cp "$EGRESS" "$T/wf.egress"
  run "$e" "$r" apply --seat "worker=$P_RO"
  [ "$rc" -eq 0 ] && has "$out" "apply: REFUSED (provider_not_write_usable)" && has "$out" "usable for read-only seats" \
    || { echo "--seat worker=read-only: rc=$rc out=$out"; return 1; }
  run "$e" "$r" apply --grant-write "worker=$P_RO"
  has "$out" "apply: REFUSED (provider_not_write_usable)" || { echo "--grant-write worker=read-only: $out"; return 1; }
  run "$e" "$r" apply --seat "heal_fix=$P_NO"
  has "$out" "apply: REFUSED (provider_not_write_usable)" || { echo "--seat heal_fix=not-usable: $out"; return 1; }
  # one refused write seat refuses the WHOLE call, to either target
  run "$e" "$r" apply --seat "refute=$P_RO" --grant "$P_RO" --grant-write "drain_fix=$P_RO"
  has "$out" "apply: REFUSED (provider_not_write_usable)" || { echo "mixed: $out"; return 1; }
  run "$e" "$r" apply --seat "worker=$P_WR" --grant-write "worker=$P_RO"
  has "$out" "apply: REFUSED (provider_not_write_usable)" || { echo "seat ok + write grant refused: $out"; return 1; }
  run "$e" "$r" apply --grant-write "worker=$P_UNPROBED"
  has "$out" "apply: REFUSED (provider_not_probed)" || { echo "unprobed: $out"; return 1; }
  run "$e" "$r" apply --grant-write "refute=$P_WR"
  has "$out" "apply: REFUSED (unknown_seat)" || { echo "read seat as write grant: $out"; return 1; }
  run "$e" "$r" apply --grant-write "worker=claude"
  has "$out" "apply: REFUSED (claude_needs_no_grant)" || { echo "claude write grant: $out"; return 1; }
  run "$e" "$r" apply --grant-write "worker=$P_WR:m"
  has "$out" "apply: REFUSED (invalid_provider_name)" || { echo "model in write grant: $out"; return 1; }
  untouched "$(cfg "$r")" "$T/wf.cfg" && untouched "$EGRESS" "$T/wf.egress" || { echo "a refusal wrote something"; return 1; }
  # a read seat still accepts a read-only-usable provider; claude on a write seat needs no probe
  run "$e" "$r" apply --seat "refute=$P_RO" --seat "worker=claude"
  has "$out" "apply routing: applied" && [ "$(jq -r '.routing.seats.refute' "$(cfg "$r")")" = "$P_RO" ] \
    && [ "$(jq -r '.routing.seats.worker' "$(cfg "$r")")" = "claude" ] || { echo "read seat / claude worker: $out"; return 1; }
}

# c_write_seat — a write-seat route is a REQUEST: it never writes a write grant (or a grant).
c_write_seat() {
  local e="$1" r; r="$(fresh ws)"
  run "$e" "$r" apply --seat "worker=$P_WR:m1"
  [ "$rc" -eq 0 ] && has "$out" "apply routing: applied (created" && [ "$(jq -r '.routing.seats.worker' "$(cfg "$r")")" = "$P_WR:m1" ] \
    || { echo "rc=$rc out=$out"; return 1; }
  [ ! -e "$EGRESS" ] || { echo "a write-seat route wrote the user-scope file: $(cat "$EGRESS")"; return 1; }
  seed_egress "$(slug_of ws)"; cp "$EGRESS" "$T/ws.egress"
  run "$e" "$r" apply --seat "heal_fix=$P_WR"
  has "$out" "apply routing: applied" && untouched "$EGRESS" "$T/ws.egress" || { echo "seat write touched egress: $out"; return 1; }
}

# c_write_blocked — a write seat is refused at config time where write-run.sh would refuse every
# routed edit (its --check-repo mode decides; this test restates no rule).
c_write_blocked() {
  local e="$1" r s; r="$(fresh wb)"; s="$(slug_of wb)"
  mkdir -p "$r/.claude"
  printf '%s\n' '{"permissions":{"allow":["Bash"]}}' > "$r/.claude/settings.local.json"
  seed_egress "$s"; cp "$EGRESS" "$T/wb.egress"
  run "$e" "$r" apply --seat "worker=$P_WR"
  [ "$rc" -eq 0 ] && has "$out" "apply: REFUSED (write_blocked_here) — write_repo_settings_present: " && [ ! -e "$(cfg "$r")" ] \
    || { echo "--seat worker in a blocked repo: rc=$rc out=$out"; return 1; }
  run "$e" "$r" apply --grant-write "worker=$P_WR"
  has "$out" "apply: REFUSED (write_blocked_here) — write_repo_settings_present: " && untouched "$EGRESS" "$T/wb.egress" \
    || { echo "--grant-write in a blocked repo: $out"; return 1; }
  # one blocked write seat refuses the WHOLE call, to either target
  run "$e" "$r" apply --seat "refute=$P_WR" --grant "$P_WR" --seat "heal_fix=$P_WR"
  has "$out" "apply: REFUSED (write_blocked_here)" && [ ! -e "$(cfg "$r")" ] && untouched "$EGRESS" "$T/wb.egress" \
    || { echo "mixed call in a blocked repo: $out"; return 1; }
  # read seats and --grant never ask the repo check
  run "$e" "$r" apply --seat "refute=$P_WR" --grant "$P_WR"
  has "$out" "apply routing: applied (created" && has "$out" "apply grant: applied" || { echo "read seat in a blocked repo: $out"; return 1; }
  # the label-only file the telemetry hook writes does not block
  jq -n '{env: {OTEL_RESOURCE_ATTRIBUTES: "service.name=wb,service.version=1.0.0"}}' > "$r/.claude/settings.local.json"
  run "$e" "$r" apply --seat "worker=$P_WR" --grant-write "worker=$P_WR"
  has "$out" "apply routing: applied" && has "$out" "apply write grant: applied" && [ "$(jq -r '.routing.seats.worker' "$(cfg "$r")")" = "$P_WR" ] \
    || { echo "label-only file: $out"; return 1; }
  # outside git a routed edit cannot run: the write seat is refused, not checked
  r="$T/wb-nogit"; rm -rf "$r"; mkdir -p "$r"
  run "$e" "$r" apply --seat "worker=$P_WR"
  has "$out" "apply: REFUSED (write_blocked_here) — not checked: " && [ ! -e "$(cfg "$r")" ] || { echo "non-git: $out"; return 1; }
}

# stub_write_run_dir <dir> <engine> <silent|missing> — a scratch scripts dir holding <engine> as
# setup-routing.sh, its real siblings, and adapters/ symlinked file by file, except
# adapters/providers/write-run.sh: a stub that prints nothing (silent) or no file at all (missing).
stub_write_run_dir() {
  local d="$1" e="$2" mode="$3" f
  rm -rf "$d"; mkdir -p "$d/adapters/providers"
  for f in resolve-routing.sh resolve-egress-config.sh setup-providers.sh contained-path-lib.sh; do cp "$HERE/$f" "$d/$f"; done
  cp "$e" "$d/setup-routing.sh"
  local _ln; _ln=(); for f in "$HERE/adapters"/*; do [ "${f##*/}" = providers ] || _ln+=("$f"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$d/adapters/"
  _ln=(); for f in "$HERE/adapters/providers"/*; do [ "${f##*/}" = write-run.sh ] || _ln+=("$f"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$d/adapters/providers/"
  [ "$mode" = silent ] && printf '#!/usr/bin/env bash\nexit 0\n' > "$d/adapters/providers/write-run.sh"
  return 0
}

# c_write_noanswer — when write-run.sh --check-repo gives no answer, or write-run.sh is missing,
# a write seat is refused as not checked (a routed edit could not be shown to run here).
c_write_noanswer() {
  local e="$1" r d; r="$(fresh wn)"
  d="$T/wn-silent"; stub_write_run_dir "$d" "$e" silent
  run "$d/setup-routing.sh" "$r" apply --seat "worker=$P_WR"
  [ "$rc" -eq 0 ] && has "$out" "apply: REFUSED (write_blocked_here) — not checked: write-run.sh --check-repo gave no answer" && [ ! -e "$(cfg "$r")" ] \
    || { echo "silent write-run.sh: rc=$rc out=$out"; return 1; }
  d="$T/wn-missing"; stub_write_run_dir "$d" "$e" missing
  run "$d/setup-routing.sh" "$r" apply --seat "worker=$P_WR"
  [ "$rc" -eq 0 ] && has "$out" "apply: REFUSED (write_blocked_here) — not checked: write-run.sh is missing at" && [ ! -e "$(cfg "$r")" ] \
    || { echo "missing write-run.sh: rc=$rc out=$out"; return 1; }
}

# c_grant_write — writes `repos.<slug>.write_grants.<seat>` ONLY.
c_grant_write() {
  local e="$1" r s n c; r="$(fresh gw)"; s="$(slug_of gw)"
  run "$e" "$r" apply --grant-write "worker=$P_WR"
  [ "$rc" -eq 0 ] && has "$out" "apply write grant: applied (created" || { echo "create: rc=$rc out=$out"; return 1; }
  jq -e --arg s "$s" --arg p "$P_WR" '.repos[$s].write_grants == {worker: [$p]} and (.repos[$s] | has("providers") | not)' "$EGRESS" >/dev/null \
    || { echo "created egress wrong: $(cat "$EGRESS")"; return 1; }
  [ ! -e "$(cfg "$r")" ] || { echo "a write grant wrote the repo config"; return 1; }
  # merge over a seeded file: one backup equal to the pre-write file, only write_grants changes
  rm -f "$EGRESS"; seed_egress "$s"
  jq --arg s "$s" '.repos[$s].write_grants = {worker: ["zeta"]}' "$EGRESS" > "$EGRESS.t" && mv "$EGRESS.t" "$EGRESS"
  cp "$EGRESS" "$T/gw.before"
  run "$e" "$r" apply --grant-write "worker=$P_WR" --grant-write "heal_fix=$P_WR"
  [ "$rc" -eq 0 ] && has "$out" "apply write grant: applied" && has "$out" "backup: " || { echo "merge: rc=$rc out=$out"; return 1; }
  [ "$(nbackups "$EGRESS")" = "1" ] && cmp -s "$T/gw.before" "$(first_backup "$EGRESS")" || { echo "want exactly 1 backup equal to the pre-write file"; return 1; }
  jq -e --arg s "$s" --arg p "$P_WR" '.repos[$s].write_grants == {worker: ["zeta", $p], heal_fix: [$p]}' "$EGRESS" >/dev/null \
    || { echo "write_grants wrong: $(cat "$EGRESS")"; return 1; }
  [ "$(jq -S --arg s "$s" 'del(.repos[$s].write_grants)' "$EGRESS")" = "$(jq -S --arg s "$s" 'del(.repos[$s].write_grants)' "$T/gw.before")" ] \
    || { echo "another key changed (providers included): $(cat "$EGRESS")"; return 1; }
  # the resolver every run uses agrees
  c="$( cd "$r" && bash "$HERE/resolve-egress-config.sh" | sed -n 's/^PROVIDER_WRITE_GRANTS=//p' )"
  has ",$c," ",worker:$P_WR," && has ",$c," ",heal_fix:$P_WR," || { echo "resolver PROVIDER_WRITE_GRANTS=$c"; return 1; }
  # idempotent: a second identical call is a no-op with no new backup
  cp "$EGRESS" "$T/gw.after"; n="$(nbackups "$EGRESS")"
  run "$e" "$r" apply --grant-write "worker=$P_WR" --grant-write "heal_fix=$P_WR"
  has "$out" "apply write grant: no-op — already write-granted" && cmp -s "$EGRESS" "$T/gw.after" && [ "$(nbackups "$EGRESS")" = "$n" ] \
    || { echo "second apply: $out"; return 1; }
  [ ! -e "$(cfg "$r")" ] || { echo "a write grant wrote the repo config"; return 1; }
  # a wrong-shaped write_grants aborts, byte-identical
  jq --arg s "$s" '.repos[$s].write_grants = {worker: "x"}' "$EGRESS" > "$EGRESS.t" && mv "$EGRESS.t" "$EGRESS"; rm -f "$EGRESS".backup.*
  cp "$EGRESS" "$T/gw.bad"
  run "$e" "$r" apply --grant-write "worker=$P_WR"
  has "$out" "apply write grant: ABORTED (egress_unexpected_shape)" && untouched "$EGRESS" "$T/gw.bad" || { echo "bad shape: $out"; return 1; }
}

# c_remove_write — remove deletes this repo's write_grants (and providers), nothing else.
c_remove_write() {
  local e="$1" r s; r="$(fresh rw)"; s="$(slug_of rw)"
  seed_egress "$s"
  jq --arg s "$s" '.repos[$s].write_grants = {worker: ["zeta"]} | .repos["other/repo"].write_grants = {worker: ["keepme"]}' "$EGRESS" > "$EGRESS.t" && mv "$EGRESS.t" "$EGRESS"
  cp "$EGRESS" "$T/rw.before"
  run "$e" "$r" remove
  [ "$rc" -eq 0 ] && has "$out" "remove grant: removed" || { echo "remove: rc=$rc out=$out"; return 1; }
  jq -e --arg s "$s" '.repos[$s] | (has("write_grants") or has("providers")) | not' "$EGRESS" >/dev/null || { echo "write_grants still present: $(cat "$EGRESS")"; return 1; }
  [ "$(jq -S . "$EGRESS")" = "$(jq -S --arg s "$s" 'del(.repos[$s].providers) | del(.repos[$s].write_grants)' "$T/rw.before")" ] \
    || { echo "another key changed: $(cat "$EGRESS")"; return 1; }
  # write grants alone are still removed (not a no-op)
  r="$(fresh rw2)"; s="$(slug_of rw2)"; mkdir -p "$(dirname "$EGRESS")"
  jq -n --arg s "$s" '{schema_version: 1, repos: {($s): {write_grants: {worker: ["zeta"]}}}}' > "$EGRESS"
  run "$e" "$r" remove
  has "$out" "remove grant: removed" && jq -e --arg s "$s" '.repos[$s] | has("write_grants") | not' "$EGRESS" >/dev/null \
    || { echo "write-grant-only remove: $out"; return 1; }
}

# c_status_write — status shows write grants and resolves every write seat.
c_status_write() {
  local e="$1" r; r="$(fresh st)"
  run "$e" "$r" status
  has "$out" "write grants (user scope, this repo, <seat>:<provider>): (none)" \
    && has "$out" "worker: provider=claude model= source=default reason=" \
    && has "$out" "drain_fix: provider=claude model= source=default reason=" || { echo "default: $out"; return 1; }
  bash "$e" apply --seat "worker=$P_WR" --grant "$P_WR" --repo "$r" >/dev/null 2>&1
  run "$e" "$r" status
  has "$out" "worker: provider=claude model= source=config reason=write_not_granted" || { echo "no write grant: $out"; return 1; }
  run "$e" "$r" apply --grant-write "worker=$P_WR"
  has "$out" "verify:" && has "$out" "write grants (user scope, this repo, <seat>:<provider>): worker:$P_WR" \
    && has "$out" "worker: provider=$P_WR model= source=config reason=" || { echo "write-granted: $out"; return 1; }
  # D2 in the verify block: the fix seats stay on Claude
  has "$out" "heal_fix: provider=claude model= source=default reason=" || { echo "heal_fix inherited: $out"; return 1; }
  # the command layer's one-call shape: seat + grant + write grant, each its own headline
  r="$(fresh sc)"
  run "$e" "$r" apply --seat "drain_fix=$P_WR" --grant "$P_WR" --grant-write "drain_fix=$P_WR"
  has "$out" "apply routing: applied (created" && has "$out" "apply grant: applied (created" && has "$out" "apply write grant: applied" \
    && has "$out" "drain_fix: provider=$P_WR model= source=config reason=" \
    && jq -e --arg s "$(slug_of sc)" --arg p "$P_WR" '.repos[$s].providers == [$p] and .repos[$s].write_grants == {drain_fix: [$p]}' "$EGRESS" >/dev/null \
    || { echo "combined call: $out"; return 1; }
}

c_status_json() {
  local e="$1" r c s j; r="$(fresh sj)"; s="$(slug_of sj)"; c="$(cfg "$r")"
  seed_egress "$s"
  jq --arg s "$s" --arg w "$P_WR" '.repos[$s].providers += [$w] | .repos[$s].write_grants = {worker: [$w]}' "$EGRESS" > "$T/sj.e" && mv "$T/sj.e" "$EGRESS"
  mkdir -p "$r/.supervisor"; printf '{"routing":{"seats":{"refute":"%s:m-1","worker":["%s","claude"]},"on_unavailable":"strict"}}\n' "$P_RO" "$P_WR" > "$c"
  cp "$c" "$T/sj.cfg"; cp "$EGRESS" "$T/sj.egress"
  j="$(bash "$e" status --json --repo "$r" 2>/dev/null)" || { echo "status --json: non-zero exit"; return 1; }
  printf '%s' "$j" | jq -se 'length == 1' >/dev/null || { echo "not one JSON document: $j"; return 1; }
  printf '%s' "$j" | jq -e --arg s "$s" --arg w "$P_WR" --arg ro "$P_RO" '
    .schema_version == 1 and .repo == $s and .routing_state == "present" and .routing.on_unavailable == "strict"
    and .grants == ["zeta", $w] and .write_grants == {worker: [$w]}
    and (.seats | length) == 17 and ([.seats[] | select(.kind == "write") | .id] == ["worker", "heal_fix", "drain_fix"])
    and (.seats[] | select(.id == "refute") | .configured == ($ro + ":m-1") and .source == "config" and .on_unavailable == "strict")
    and (.seats[] | select(.id == "worker") | .configured == [$w, "claude"])
    and (.seats[] | select(.id == "plan_reviewer") | .provider == "claude" and .source == "default" and .model == null and .reason == null and .configured == null)' >/dev/null \
    || { echo "status --json shape: $j"; return 1; }
  untouched "$c" "$T/sj.cfg" && untouched "$EGRESS" "$T/sj.egress" || { echo "status --json wrote something"; return 1; }
  # no config, no egress, no git repo: still one object, nulls not errors
  rm -rf "$T/sj-plain"; mkdir -p "$T/sj-plain"; rm -rf "$HOME/.claude"
  j="$(bash "$e" status --json --repo "$T/sj-plain" 2>/dev/null)"
  printf '%s' "$j" | jq -e '.repo == null and .routing_state == "no_config" and .routing == null and .grants == [] and .write_grants == {} and (.seats | length) == 17' >/dev/null \
    || { echo "status --json with nothing: $j"; return 1; }
}

c_revoke_seat() {
  local e="$1" r c; r="$(fresh rs)"; c="$(cfg "$r")"
  seed_cfg "$r"
  jq --arg ro "$P_RO" '.routing = {seats: {refute: $ro, red_team: ($ro + ":m")}, on_unavailable: "strict"}' "$c" > "$T/rs.c" && mv "$T/rs.c" "$c"
  cp "$c" "$T/rs.cfg"
  run "$e" "$r" revoke --seat refute
  [ "$rc" -eq 0 ] && has "$out" "revoke routing: revoked" || { echo "revoke --seat: rc=$rc out=$out"; return 1; }
  [ "$(jq -S . "$c")" = "$(jq -S 'del(.routing.seats.refute)' "$T/rs.cfg")" ] || { echo "more than the one seat changed: $(cat "$c")"; return 1; }
  [ "$(nbackups "$c")" = "1" ] && cmp -s "$T/rs.cfg" "$(first_backup "$c")" || { echo "backup missing or differs"; return 1; }
  [ ! -e "$EGRESS" ] || { echo "a seat revoke wrote the egress file"; return 1; }
  run "$e" "$r" revoke --seat red_team
  jq -e '.routing == {on_unavailable: "strict"} and .auto_review == false' "$c" >/dev/null || { echo "emptied .seats not deleted, or on_unavailable lost: $(cat "$c")"; return 1; }
  cp "$c" "$T/rs.cfg2"
  run "$e" "$r" revoke --seat red_team
  has "$out" "revoke routing: no-op" && cmp -s "$c" "$T/rs.cfg2" && [ "$(nbackups "$c")" = "2" ] || { echo "second revoke not a no-op: $out"; return 1; }
  # the last seat AND no other routing key: .routing itself goes
  jq --arg ro "$P_RO" '.routing = {seats: {refute: $ro}}' "$c" > "$T/rs.c" && mv "$T/rs.c" "$c"
  run "$e" "$r" revoke --seat refute
  jq -e 'has("routing") | not' "$c" >/dev/null || { echo "an emptied .routing was left behind: $(cat "$c")"; return 1; }
  run "$e" "$r" revoke --seat nosuchseat
  has "$out" "REFUSED (unknown_seat)" || { echo "unknown seat not refused: $out"; return 1; }
}

c_seats() {
  local e="$1" r c n; r="$(fresh ss)"; c="$(cfg "$r")"
  seed_cfg "$r"
  : > "$SMOKE_LOG"
  run "$e" "$r" apply --seats "refute=$P_RO,heal_voter=$P_RO,red_team=$P_WR:m1"
  [ "$rc" -eq 0 ] && has "$out" "apply routing: applied" || { rm -f "$SMOKE_LOG"; echo "apply --seats: rc=$rc out=$out"; return 1; }
  jq -e --arg ro "$P_RO" --arg w "$P_WR" '.routing.seats == {refute: $ro, heal_voter: $ro, red_team: ($w + ":m1")}' "$c" >/dev/null \
    && [ "$(nbackups "$c")" = "1" ] || { rm -f "$SMOKE_LOG"; echo "three seats, one backup: $(cat "$c")"; return 1; }
  # ONE provider check for the whole list: each probed provider's smoke ran exactly once — the
  # garbage-smoke $P_NO twice, its one failed smoke plus the check's one retry of it.
  local nno log
  log="$(cat "$SMOKE_LOG")"; rm -f "$SMOKE_LOG"
  n="$(grep -c "^lwstub-$P_RO\$" <<<"$log")"; nno="$(grep -c "^lwstub-$P_NO\$" <<<"$log")"
  [ "$n" = "1" ] && [ "$nno" = "2" ] && [ "$(grep -v "^lwstub-$P_NO\$" <<<"$log" | sort | uniq -d | wc -l | tr -d ' ')" = "0" ] \
    || { echo "smokes not once each ($n, $P_NO: $nno): $log"; return 1; }
  # an empty item is REFUSED, never skipped; nothing written
  cp "$c" "$T/ss.cfg"
  for v in "refute=$P_RO,,red_team=$P_RO" ",refute=$P_RO" "refute=$P_RO,"; do
    run "$e" "$r" apply --seats "$v"
    [ "$rc" -eq 0 ] && has "$out" "REFUSED (invalid_route)" && untouched_since "$c" "$T/ss.cfg" 1 || { echo "apply --seats '$v': $out"; return 1; }
  done
  run "$e" "$r" revoke --seats "refute,"
  has "$out" "REFUSED (unknown_seat)" && untouched_since "$c" "$T/ss.cfg" 1 || { echo "revoke --seats with an empty item: $out"; return 1; }
  # one bad item refuses the whole list
  run "$e" "$r" apply --seats "refute=claude,nosuchseat=$P_RO"
  has "$out" "REFUSED (unknown_seat)" && untouched_since "$c" "$T/ss.cfg" 1 || { echo "one bad seat in the list: $out"; return 1; }
  # revoke --seats takes back exactly the listed seats
  run "$e" "$r" revoke --seats "refute,heal_voter"
  has "$out" "revoke routing: revoked" && jq -e --arg w "$P_WR" '.routing.seats == {red_team: ($w + ":m1")}' "$c" >/dev/null || { echo "revoke --seats: $out $(cat "$c")"; return 1; }
  out="$(bash "$e" status --seats "refute" --repo "$r" 2>&1)"; [ $? -eq 2 ] || { echo "--seats on status: not exit 2"; return 1; }
  out="$(bash "$e" apply --seats "" --repo "$r" 2>&1)"; [ $? -eq 2 ] || { echo "empty --seats: not exit 2"; return 1; }
}

c_revoke_grant() {
  local e="$1" r s; r="$(fresh rg)"; s="$(slug_of rg)"
  seed_egress "$s"
  jq --arg s "$s" --arg w "$P_WR" --arg ro "$P_RO" '.repos[$s].providers = ["zeta", $w, $ro]
    | .repos[$s].write_grants = {worker: [$w], drain_fix: [$w, $ro]} | .repos["other/repo"].providers += [$w]' "$EGRESS" > "$T/rg.e" && mv "$T/rg.e" "$EGRESS"
  cp "$EGRESS" "$T/rg.egress"
  run "$e" "$r" revoke --grant-write "drain_fix=$P_RO"
  [ "$rc" -eq 0 ] && has "$out" "revoke grant: revoked" || { echo "revoke --grant-write: $out"; return 1; }
  [ "$(jq -S . "$EGRESS")" = "$(jq -S --arg s "$s" --arg w "$P_WR" '.repos[$s].write_grants.drain_fix = [$w]' "$T/rg.egress")" ] || { echo "write-grant revoke changed more: $(cat "$EGRESS")"; return 1; }
  [ "$(nbackups "$EGRESS")" = "1" ] && cmp -s "$T/rg.egress" "$(first_backup "$EGRESS")" || { echo "backup missing or differs"; return 1; }
  cp "$EGRESS" "$T/rg.egress2"
  run "$e" "$r" revoke --grant "$P_WR"
  [ "$(jq -S . "$EGRESS")" = "$(jq -S --arg s "$s" --arg ro "$P_RO" '.repos[$s].providers = ["zeta", $ro] | del(.repos[$s].write_grants)' "$T/rg.egress2")" ] \
    || { echo "--grant did not take the provider out of providers and every write list (or touched more): $(cat "$EGRESS")"; return 1; }
  jq -e --arg w "$P_WR" '.repos["other/repo"].providers == ["keepme", $w] and .extra.k == [1, 2]' "$EGRESS" >/dev/null || { echo "another repo's grant or key changed"; return 1; }
  [ ! -e "$(cfg "$r")" ] || { echo "a grant revoke wrote the repo config"; return 1; }
  cp "$EGRESS" "$T/rg.egress3"
  run "$e" "$r" revoke --grant "$P_WR"
  has "$out" "revoke grant: no-op" && cmp -s "$EGRESS" "$T/rg.egress3" && [ "$(nbackups "$EGRESS")" = "2" ] || { echo "second revoke not a no-op: $out"; return 1; }
  run "$e" "$r" revoke --grant claude
  has "$out" "REFUSED (claude_needs_no_grant)" && cmp -s "$EGRESS" "$T/rg.egress3" || { echo "claude revoke: $out"; return 1; }
  # the last grant goes: the emptied list is deleted, not left as []
  run "$e" "$r" revoke --grant zeta --grant "$P_RO"
  jq -e --arg s "$s" '.repos[$s] | has("providers") | not' "$EGRESS" >/dev/null || { echo "an emptied providers list was left behind: $(cat "$EGRESS")"; return 1; }
}

# c_reuse — apply minutes after a passing full check reuses that check's write-seat verdict: no
# smoke and no permission probe for the provider, and one `apply verdict: reused` line saying so;
# with no recorded verdict (a fresh cache path) the same apply probes it and says nothing of reuse.
c_reuse() {
  local e="$1" r vc="$T/reuse-verdicts.tsv"; r="$(fresh ru)"; rm -f "$vc"
  LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$vc" bash "$(dirname "$e")/setup-providers.sh" check >/dev/null 2>&1
  [ -s "$vc" ] || { echo "the full check recorded no verdict at $vc"; return 1; }
  : > "$SMOKE_LOG"
  out="$(LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$vc" bash "$e" apply --seat "worker=$P_WR" --repo "$r" 2>&1)"; rc=$?
  local calls; calls="$(grep -E "^lwstub-$P_WR( perm)?\$" "$SMOKE_LOG")"; rm -f "$SMOKE_LOG"
  [ -z "$calls" ] || { echo "a reused provider got a model call again: $calls"; return 1; }
  [ "$rc" -eq 0 ] && has "$out" "apply routing: applied (created" || { echo "apply after check: rc=$rc out=$out"; return 1; }
  has "$out" "apply verdict: reused — $P_WR: verdict recorded " && has "$out" " min ago, CLI version 1.0.0, reuse window " \
    || { echo "no reuse line naming provider, time, age, version and window: $out"; return 1; }
  # No recorded verdict: the same apply probes and prints no reuse line.
  r="$(fresh ru2)"; rm -f "$T/reuse-none.tsv"; : > "$SMOKE_LOG"
  out="$(LOOMWRIGHT_PROVIDER_VERDICT_CACHE="$T/reuse-none.tsv" bash "$e" apply --seat "worker=$P_WR" --repo "$r" 2>&1)"
  grep -q "^lwstub-$P_WR\$" "$SMOKE_LOG" || { rm -f "$SMOKE_LOG"; echo "no recorded verdict, yet no smoke: $out"; return 1; }
  rm -f "$SMOKE_LOG"
  has "$out" "apply verdict: reused" && { echo "a reuse line with nothing recorded: $out"; return 1; }
  has "$out" "apply routing: applied (created" || { echo "apply without a recorded verdict: $out"; return 1; }
}

# c_refuse_downgrade — a REFUSED provider_not_write_usable / provider_not_usable line also names the
# column and raw reason of the check's `downgraded:` line; the existing message text stays.
c_refuse_downgrade() {
  local e="$1" r; r="$(fresh rd)"
  run "$e" "$r" apply --seat "worker=$P_RO"
  [ "$rc" -eq 0 ] && has "$out" "apply: REFUSED (provider_not_write_usable) — \`setup-providers.sh check\` reports '$P_RO' as: usable for read-only seats. Write seat 'worker' takes only a provider marked exactly 'usable for write seats'; nothing was written." \
    && has "$out" "nothing was written. Downgraded: permissions — unpinnable." || { echo "write refusal: $out"; return 1; }
  run "$e" "$r" apply --seat "refute=$P_NO"
  has "$out" "apply: REFUSED (provider_not_usable) — \`setup-providers.sh check\` reports '$P_NO' as: not usable: auth. Only a provider marked" \
    && has "$out" "nothing was written. Downgraded: auth — unknown (smoke failed: unparseable)." || { echo "usable refusal: $out"; return 1; }
  [ "$(printf '%s\n' "$out" | grep -c 'REFUSED')" = "1" ] || { echo "more than one REFUSED line: $out"; return 1; }
  [ ! -e "$(cfg "$r")" ] || { echo "a refusal wrote the config"; return 1; }
}

# c_usage_sync <engine> — the usage line a usage error prints (usage_die) and the header's USAGE block (what --help
# prints) are two texts kept by hand; a flag added to one and not the other tells a caller it doesn't exist.
c_usage_sync() {
  local line flags f missing=""
  line="$(bash "$1" no-such-subcommand 2>&1 >/dev/null | grep 'usage: setup-routing.sh')"
  [ -n "$line" ] || { echo "a usage error printed no usage line"; return 1; }
  flags="$(sed -n '/^# USAGE$/,/^#     --repo/p' "$1" | grep -o -E -- '--[a-z][a-z-]*' | sort -u)"
  [ -n "$flags" ] || { echo "no flags read from the USAGE block"; return 1; }
  for f in $flags; do
    case "$line" in *"$f"*) ;; *) missing="$missing $f" ;; esac
  done
  [ -z "$missing" ] || { echo "the usage line lacks:$missing"; return 1; }
}

CASES="c_usage c_usage_sync c_status_default c_status_routed c_verdict_readonly c_verdict_write c_verdict_refused c_refuse_names c_create c_merge c_idempotent c_array c_on_unavailable c_grant c_remove c_malformed c_symlink c_outside c_inside_link c_ancestor_link c_mode c_no_slug c_write_refused c_write_seat c_write_blocked c_write_noanswer c_grant_write c_remove_write c_status_write c_status_json c_revoke_seat c_revoke_grant c_seats c_reuse c_refuse_downgrade"

echo "== setup-routing.sh =="
for c in $CASES; do
  if msg="$($c "$ENGINE")"; then ok "$c"; else no "$c" "$msg"; fi
done

echo "== mutation controls (each must turn its case red) =="
# mutant <name> <awk program> <case> — scratch copy beside copies of the scripts it calls; gated.
mutant() {
  local name="$1" prog="$2" case_fn="$3" d="$T/mut-$1" f
  mkdir -p "$d"
  for f in resolve-routing.sh resolve-egress-config.sh setup-providers.sh contained-path-lib.sh; do cp "$HERE/$f" "$d/$f"; done
  ln -s "$HERE/adapters" "$d/adapters"
  awk "$prog" "$ENGINE" > "$d/setup-routing.sh"
  if [ ! -s "$d/setup-routing.sh" ] || cmp -s "$d/setup-routing.sh" "$ENGINE" || ! bash -n "$d/setup-routing.sh" 2>/dev/null; then
    no "MUTATION CONTROL $name: mutant is empty, identical or does not parse — control inconclusive"; return 0
  fi
  if "$case_fn" "$d/setup-routing.sh" >/dev/null 2>&1; then
    no "MUTATION CONTROL $name: $case_fn still PASSES against the mutant"
  else
    ok "MUTATION CONTROL $name: $case_fn is red against the mutant"
  fi
}
mutant seats-probe-per-seat '{ if (index($0, "[ \"$VERDICTS_LOADED\" -eq 0 ] || return 0")) next; print }' c_seats
mutant remove-deletes-everything '{ if (index($0, "proposed=\"$(jq '\''del(.routing)'\''")) sub(/del\(\.routing\)/, "del(.)"); print }' c_remove
mutant no-containment '{ if (index($0, "cpl_check_write \"$1\" \"$CFG\" \"$REPO\" symlink")) sub(/cpl_check_write/, "true"); print }' c_outside
mutant revoke-routing-no-guard '/^revoke_routing\(\)/ { f = 1 } f && index($0, "refuse_cfg") { sub(/refuse_cfg/, "true"); f = 0 } { print }' c_outside
mutant revoke-grant-no-symlink-guard '/^revoke_grant\(\)/ { f = 1 } f && index($0, "refuse_symlink") { sub(/refuse_symlink/, "true"); f = 0 } { print }' c_symlink
mutant no-verdict-gate '/^provider_usable\(\) \{/ { print; print "  return 0"; next } { print }' c_verdict_refused
mutant no-idempotent-exit '/if \[ "\$proposed" = "\$current" \]; then/ { skip = 4 } skip > 0 { skip--; next } { print }' c_idempotent
mutant write-gate-accepts-read-only '/^provider_write_usable\(\) \{/ { inw = 1 } inw && /"usable for write seats"\) repo_write_ok/ { sub(/"usable for write seats"\)/, "\"usable for read-only seats\"|\"usable for write seats\")"); inw = 0 } { print }' c_write_refused
mutant revoke-grant-leaves-write-grants '{ if (index($0, ".value -= ($g + [$w[]")) sub(/\$g \+ /, ""); print }' c_revoke_grant
mutant usage-line-drops-seats '{ if (index($0, "usage: setup-routing.sh status")) gsub(/ \[--seats [^]]*\]/, ""); print }' c_usage_sync
mutant seats-skip-empty-item '{ if (index($0, "[ -n \"$_item\" ] || _item=\",\"")) next; print }' c_seats
mutant revoke-seat-deletes-routing '{ if (index($0, ".routing.seats = ((.routing.seats // {}) | with_entries(")) $0 = "      del(.routing) | ."; print }' c_revoke_seat
mutant no-write-blocked-refusal '{ if (index($0, "[ \"$REPO_CHECK\" = \"ok\" ] && return 0")) $0 = "  return 0"; print }' c_write_blocked
mutant check-without-reuse '{ if (index($0, "bash \"$PROBE\" check --reuse")) sub(/ check --reuse/, " check"); print }' c_reuse
mutant write-refusal-no-downgrade '{ if (index($0, "REFUSED (provider_not_write_usable)")) sub(/\$\(downgrade_suffix "\$2"\)/, ""); print }' c_refuse_downgrade
mutant usable-refusal-no-downgrade '{ if (index($0, "REFUSED (provider_not_usable)")) sub(/\$\(downgrade_suffix "\$2"\)/, ""); print }' c_refuse_downgrade

echo
echo "test-setup-routing: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
