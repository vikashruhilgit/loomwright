declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
# --------------------------------------------------------------------------------------
# DS — the drain_fix write seat (the driver header's SEAT block): resolved once at `start`, handed to every
# fix worker spawn as `write_seat`, logged as one stderr line, and a review-only drain pushes nothing
# --------------------------------------------------------------------------------------
echo "DS: the drain_fix write seat"
DS_SKILL="$REPO/loomwright/skills/review-heal/SKILL.md"
DS_ROOT_DIR="$(cd "$HERE/.." && pwd)"
DS_GIT=(git -c user.email=t@t.t -c user.name=t -c commit.gpgsign=false)
# a scratch plugin tree: the REAL resolver, its consent reader and run-root.sh, plus one stub provider-table
# entry (never the repo's table), so the routed answer comes from the resolver's own precedence and consent
DS_P="$WORK/ds-plugin"; mkdir -p "$DS_P/scripts/adapters/providers"
cp "$HERE/resolve-routing.sh" "$HERE/resolve-egress-config.sh" "$HERE/run-root.sh" "$DS_P/scripts/"
cp "$HERE"/adapters/providers/provider-*.sh "$DS_P/scripts/adapters/providers/"
printf 'PROVIDER_CLI_NAME="%s"\n' ds-stub-cli > "$DS_P/scripts/adapters/providers/provider-dsstub.sh"
DS_RESOLVER="bash $DS_P/scripts/resolve-routing.sh"
# a counting stand-in for the resolver: logs its argv, prints the six lines in $C/routing.answer
DS_COUNT="$WORK/ds-routing-count"
printf '%s' '#!/usr/bin/env bash
printf "%s\n" "$*" >> "$DS_CALLS"
cat "$DS_ANSWER"
' > "$DS_COUNT"; chmod +x "$DS_COUNT"
ds_count_cmd() { printf 'env DS_CALLS=%s DS_ANSWER=%s %s' "$C/routing.log" "$C/routing.answer" "$DS_COUNT"; }
ds_answer() { printf 'SEAT=drain_fix\nPROVIDER=%s\nMODEL=%s\nSOURCE=%s\nREASON=%s\nON_UNAVAILABLE=%s\n' "$@" > "$C/routing.answer"; : > "$C/routing.log"; }
# ds_drv <args…> — drv, every instruction and every stderr line of the case kept ($C/ds.outs, $C/ds.errs)
ds_drv() { drv "$DRIVER" "$@"; printf '%s\n' "$OUT" >> "$C/ds.outs"; printf '%s\n' "$ERR" >> "$C/ds.errs"; }
ds_seat_lines() { grep -c '^seat_routing drain_fix ' "$1" 2>/dev/null || true; }
ds_sidecar() { cat "$DS_STATE"/.supervisor/review-heal/*.next-step.json 2>/dev/null; }
# ds_repo — the case root as a git checkout (origin = the acme/widgets slug the grants are keyed by), the routing
# config in the run root only, and a linked drain worktree marked to it (the dispatcher's shape); sets DS_WT
ds_repo() { # <config json>
  : > "$C/ds.outs"; : > "$C/ds.errs"
  "${DS_GIT[@]}" -C "$C_ROOT" init -q && git -C "$C_ROOT" remote add origin https://github.com/acme/widgets.git
  printf '.supervisor/\n' > "$C_ROOT/.gitignore"
  "${DS_GIT[@]}" -C "$C_ROOT" add .gitignore && "${DS_GIT[@]}" -C "$C_ROOT" commit -qm base
  mkdir -p "$C_ROOT/.supervisor" && printf '%s' "$1" > "$C_ROOT/.supervisor/config.json"
  DS_WT="$C/wt"; git -C "$C_ROOT" worktree add -q --detach "$DS_WT" HEAD 2>/dev/null
  bash "$HERE/run-root.sh" mark "$DS_WT" "$C_ROOT" >/dev/null 2>&1
  mkdir -p "$C_HOME/.claude/loomwright"
  printf '{"schema_version":1,"repos":{"acme/widgets":{"providers":["dsstub"],"write_grants":{"drain_fix":["dsstub"]}}}}' \
    > "$C_HOME/.claude/loomwright/egress.json"
  printf '#!/bin/sh\nexit 0\n' > "$C_BIN/ds-stub-cli"; chmod +x "$C_BIN/ds-stub-cli"
}
# ds_template <provider[:model]> <on_unavailable> <prompt file> <out file> — the skill's line, filled in
ds_template() {
  local t
  t="$(grep -o 'Write seat: <PROVIDER>\[:<MODEL>\][^`]*' "$DS_SKILL" | head -n 1)"
  [ -n "$t" ] || return 1
  t="${t//"<PROVIDER>[:<MODEL>]"/$1}"; t="${t//"<ON_UNAVAILABLE>"/$2}"; t="${t//"<plugin root>"/$DS_ROOT_DIR}"
  t="${t//"<prompt_file>"/$3}"; t="${t//"<out_file>"/$4}"
  printf '%s' "$t"
}
DS_CFG='{"routing":{"on_unavailable":"strict","seats":{"drain_fix":"dsstub:m1"}}}'

# 1 — a detached drain's shape: the real resolver run from the marked worktree (no config of its own) reads the
# run root's routing; the seat's files sit in the dispatcher's scratch dir (LOOMWRIGHT_DRAIN_SEAT_DIR)
setup_case "$FIX/converged-ready"; ds_repo "$DS_CFG"; DS_STATE="$DS_WT"
# named like the driver's own dir on purpose: only `dir_owner` keeps finish from removing the launcher's dir
DS_SD="$(cd "$(mktemp -d "$WORK/loomwright-drain-seat-rh-launcher.XXXXXX")" && pwd -P)"
DRV_CWD="$DS_WT" DRV_ROUTING_CMD="$DS_RESOLVER" DRV_SEAT_DIR="$DS_SD" ds_drv --start drain
ds_start_err="$ERR"
DRV_CWD="$DS_WT" DRV_ROUTING_CMD="$DS_RESOLVER" DRV_SEAT_DIR="$DS_SD" ds_drv --result "$GOOD"
ds_ws="$(printf '%s' "$OUT" | jq -c '.write_seat // empty' 2>/dev/null)"
ds_want="$(jq -cn --arg pf "$DS_SD/drain-fix-prompt.md" --arg of "$DS_SD/drain-fix-out.json" \
  '{provider: "dsstub", model: "m1", on_unavailable: "strict", source: "config", prompt_file: $pf, out_file: $of}')"
if [ ! -e "$DS_WT/.supervisor/config.json" ] && [ "$(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null)" = "fix worker" ] \
   && [ "$(printf '%s' "$ds_ws" | jq -c 'del(.prompt_line)' 2>/dev/null)" = "$ds_want" ]; then
  ok "DS: a marked drain worktree resolves the run root's drain_fix ⇒ the fix worker spawn carries write_seat (dsstub:m1, strict, config, files in LOOMWRIGHT_DRAIN_SEAT_DIR)"
else no "DS: routed write_seat ⇒ $(printf '%s' "$OUT" | jq -c '{what, write_seat}' 2>/dev/null) err '${ds_start_err:0:200}'"; fi
ds_line="$(ds_template dsstub:m1 strict "$DS_SD/drain-fix-prompt.md" "$DS_SD/drain-fix-out.json")"
if [ -n "$ds_line" ] && [ "$(printf '%s' "$ds_ws" | jq -r '.prompt_line // empty')" = "$ds_line" ]; then
  ok "DS: write_seat.prompt_line is the skill's \`Write seat:\` line, filled in (provider, on_unavailable, plugin root, both files)"
else no "DS: prompt_line ⇒ '$(printf '%s' "$ds_ws" | jq -r '.prompt_line // empty' | cut -c1-160)' want '${ds_line:0:160}'"; fi
if [ "$(ds_seat_lines <(printf '%s\n' "$ds_start_err"))" = 1 ] \
   && grep -qxF "seat_routing drain_fix provider=dsstub source=config cwd=$DS_WT" <<<"$ds_start_err" \
   && [ "$(ds_seat_lines "$C/ds.errs")" = 1 ] && ! grep -q '^seat_routing' "$C/last.out"; then
  ok "DS: one \`seat_routing drain_fix provider=dsstub source=config cwd=<worktree>\` line on stderr at start, none later, none on stdout"
else no "DS: seat line ⇒ start '$(grep '^seat_routing' <<<"$ds_start_err")' total $(ds_seat_lines "$C/ds.errs")"; fi
git -C "$C_ROOT" worktree remove --force "$DS_WT" >/dev/null 2>&1

# 2 — an inline drain (no LOOMWRIGHT_DRAIN_SEAT_DIR): the driver makes its own scratch dir, records it in the
# sidecar, and removes it at finish; a routed worker's WRITE_SEAT_FAILED answer ends the run ESCALATED (other)
setup_case "$FIX/converged-ready"; ds_repo "$DS_CFG"; DS_STATE="$C_ROOT"
mkdir -p "$C/tmp"; DS_TMP="$(cd "$C/tmp" && pwd -P)"
DRV_ROUTING_CMD="$DS_RESOLVER" DRV_TMPDIR="$DS_TMP" ds_drv --start drain
DRV_ROUTING_CMD="$DS_RESOLVER" DRV_TMPDIR="$DS_TMP" ds_drv --result "$GOOD"
ds_pf="$(printf '%s' "$OUT" | jq -r '.write_seat.prompt_file // empty' 2>/dev/null)"; ds_dir="${ds_pf%/*}"
if [ -n "$ds_pf" ] && [ -d "$ds_dir" ] && case "$ds_dir" in "$DS_TMP"/loomwright-drain-seat-rh-*) true ;; *) false ;; esac \
   && [ "$(ds_sidecar | jq -r '.drain_fix_seat.dir_owner // empty')" = driver ] && [ "$(ds_sidecar | jq -r '.drain_fix_seat.dir // empty')" = "$ds_dir" ] \
   && [ "$(printf '%s' "$OUT" | jq -r '.write_seat.out_file')" = "$ds_dir/drain-fix-out.json" ]; then
  ok "DS: an inline drain (LOOMWRIGHT_DRAIN_SEAT_DIR unset) ⇒ a driver mktemp dir holds prompt_file / out_file, recorded in the sidecar"
else no "DS: inline seat dir ⇒ prompt_file '$ds_pf' sidecar $(ds_sidecar | jq -c '.drain_fix_seat' 2>/dev/null)"; fi
DRV_ROUTING_CMD="$DS_RESOLVER" DRV_TMPDIR="$DS_TMP" ds_drv --result '{"pushed": false, "push_failed": "write_seat_failed:write_timeout — the CLI ran past its bound"}'
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = push_failed ] \
   && grep -qx '  escalation_cause: other' < <(b_block) && [ -n "$ds_dir" ] && [ ! -e "$ds_dir" ]; then
  ok "DS: a routed worker's write_seat_failed answer ⇒ ESCALATED push_failed (cause other), the driver's scratch dir removed at finish"
else no "DS: inline finish ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null) dir $( [ -e "$ds_dir" ] && echo left || echo gone)"; fi

# 3 — resolved ONCE per run: a counting resolver across the fix spawn and a stopped worker's re-spawn (attempt 2)
setup_case "$FIX/converged-ready"; : > "$C/ds.outs"; : > "$C/ds.errs"; DS_STATE="$C_ROOT"
ds_answer dsstub "" config "" fallback_to_default
DRV_ROUTING_CMD="$(ds_count_cmd)" DRV_SEAT_DIR="$DS_SD" ds_drv --start drain
DRV_ROUTING_CMD="$(ds_count_cmd)" DRV_SEAT_DIR="$DS_SD" ds_drv --result "$GOOD"; ds_ws1="$(printf '%s' "$OUT" | jq -c '.write_seat // empty')"
DRV_ROUTING_CMD="$(ds_count_cmd)" DRV_SEAT_DIR="$DS_SD" ds_drv --result '{"pushed": false, "worker_stopped": "stopped", "attempt": 1}'
ds_ws2="$(printf '%s' "$OUT" | jq -c '.write_seat // empty')"
if [ "$(printf '%s' "$OUT" | jq -r '.attempt // empty')" = 2 ] && [ -n "$ds_ws1" ] && [ "$ds_ws1" = "$ds_ws2" ] \
   && [ "$(grep -c '' "$C/routing.log")" = 1 ] && grep -qxF "seat drain_fix --repo $C_ROOT" "$C/routing.log" \
   && [ "$(printf '%s' "$ds_ws1" | jq -r '.prompt_line')" = "$(ds_template dsstub fallback_to_default "$DS_SD/drain-fix-prompt.md" "$DS_SD/drain-fix-out.json")" ] \
   && [ "$(ds_seat_lines "$C/ds.errs")" = 1 ]; then
  ok "DS: resolved once at start (one resolver call, \`seat drain_fix --repo <checkout>\`), the same write_seat on the re-spawn, no model ⇒ no \`:<model>\`"
else no "DS: once ⇒ calls $(grep -c '' "$C/routing.log") '$(head -n 1 "$C/routing.log")' ws1 '${ds_ws1:0:80}' ws2 '${ds_ws2:0:80}'"; fi

# 4 — no routing (the real resolver, no config): no write_seat key, the line reads provider=claude source=default
setup_case "$FIX/converged-ready"; : > "$C/ds.outs"; : > "$C/ds.errs"; DS_STATE="$C_ROOT"
ds_drv --start drain; ds_start_err="$ERR"
ds_drv --result "$GOOD"
if [ "$(printf '%s' "$OUT" | jq -r '.what')" = "fix worker" ] && [ "$(printf '%s' "$OUT" | jq -r 'has("write_seat")')" = false ] \
   && grep -qxF "seat_routing drain_fix provider=claude source=default cwd=$C_ROOT" <<<"$ds_start_err" \
   && ! grep -q 'resolve-routing.sh seat drain_fix gave no answer' <<<"$ds_start_err" \
   && [ "$(ds_sidecar | jq -r '.drain_fix_seat | has("dir")')" = false ]; then
  ok "DS: unrouted ⇒ the fix worker spawn has no write_seat key, one provider=claude source=default line (the real resolver answered: no \`gave no answer\` line), no scratch dir"
else no "DS: unrouted ⇒ $(printf '%s' "$OUT" | jq -c '{what, write_seat}' 2>/dev/null) err '$(grep '^seat_routing' <<<"$ds_start_err")'"; fi

# 5 — strict, the provider unavailable (EMPTY PROVIDER): no fix worker; ESCALATED through the write_seat_ branch
setup_case "$FIX/converged-ready"; : > "$C/ds.outs"; : > "$C/ds.errs"; DS_STATE="$C_ROOT"
ds_answer "" "" config provider_unavailable_strict strict
DRV_ROUTING_CMD="$(ds_count_cmd)" ds_drv --start drain; ds_start_err="$ERR"
DRV_ROUTING_CMD="$(ds_count_cmd)" ds_drv --result "$GOOD"
if [ "$(printf '%s' "$OUT" | jq -r '.do')" = done ] && [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] \
   && [ "$(printf '%s' "$OUT" | jq -r '.message')" = push_failed ] && grep -qx '  escalation_cause: other' < <(b_block) \
   && ! grep -q '"what":"fix worker"' "$C/ds.outs" && grep -q '^push_failed — write_seat_failed:provider_unavailable_strict — ' "$C/comments.log" \
   && grep -qxF "seat_routing drain_fix provider= source=config cwd=$C_ROOT" <<<"$ds_start_err"; then
  ok "DS: strict + empty PROVIDER ⇒ no fix worker, ESCALATED push_failed \`write_seat_failed:provider_unavailable_strict\`, cause other; the line prints provider= empty"
else no "DS: strict empty ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message}' 2>/dev/null) comment '$(head -n 1 "$C/comments.log")'"; fi

# 6 — review-only (LOOMWRIGHT_PR_IS_FORK=1) on a ROUTED same-repo drain: no fix worker, and the PR head ref on a
# fixture bare origin is unchanged after the drain ends although the checkout holds an unpushed commit (zero pushes)
setup_case "$FIX/converged-ready"; : > "$C/ds.outs"; : > "$C/ds.errs"; DS_STATE="$C_ROOT"
ds_answer dsstub m1 config "" strict
git init -q --bare "$C/origin.git"
"${DS_GIT[@]}" -C "$C_ROOT" init -q && git -C "$C_ROOT" checkout -q -b feature/widget-config
printf 'a\n' > "$C_ROOT/f.txt"; printf '.supervisor/\n' > "$C_ROOT/.gitignore"
"${DS_GIT[@]}" -C "$C_ROOT" add f.txt .gitignore && "${DS_GIT[@]}" -C "$C_ROOT" commit -qm base
git -C "$C_ROOT" remote add origin "$C/origin.git" && git -C "$C_ROOT" push -q origin HEAD:refs/heads/feature/widget-config 2>/dev/null
ds_before="$(git --git-dir="$C/origin.git" rev-parse refs/heads/feature/widget-config 2>/dev/null)"
printf 'b\n' > "$C_ROOT/f.txt"; "${DS_GIT[@]}" -C "$C_ROOT" commit -qam unpushed
DRV_PR_IS_FORK=1 DRV_ROUTING_CMD="$(ds_count_cmd)" DRV_SEAT_DIR="$DS_SD" ds_drv --start drain
DRV_PR_IS_FORK=1 DRV_ROUTING_CMD="$(ds_count_cmd)" DRV_SEAT_DIR="$DS_SD" ds_drv --result "$GOOD"
if [ -n "$ds_before" ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = fork_no_push ] && ! grep -q '"what":"fix worker"' "$C/ds.outs" \
   && ! grep -q '"write_seat"' "$C/ds.outs" && [ "$(git --git-dir="$C/origin.git" rev-parse refs/heads/feature/widget-config)" = "$ds_before" ] \
   && [ "$(git -C "$C_ROOT" rev-parse HEAD)" != "$ds_before" ] && [ "$(ds_seat_lines "$C/ds.errs")" = 1 ] \
   && [ "$(ds_sidecar | jq -r '.fork_source // empty')" = launcher ] && [ -d "$DS_SD" ]; then
  ok "DS: LOOMWRIGHT_PR_IS_FORK=1 on a routed drain ⇒ fork_source launcher, no fix worker, no write_seat, ESCALATED fork_no_push, the bare origin's head ref unchanged, the launcher's dir left to the launcher"
else no "DS: review-only ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null) origin '$ds_before' → '$(git --git-dir="$C/origin.git" rev-parse refs/heads/feature/widget-config 2>/dev/null)' seat dir $( [ -d "$DS_SD" ] && echo kept || echo removed)"; fi

# 7 — a resolver that answers nothing reads Claude/default, named on stderr; SOURCE route_flag reads `route`
setup_case "$FIX/converged-ready"; : > "$C/ds.outs"; : > "$C/ds.errs"; DS_STATE="$C_ROOT"
DRV_ROUTING_CMD=true ds_drv --start drain; ds_start_err="$ERR"
DRV_ROUTING_CMD=true ds_drv --result "$GOOD"
if [ "$(printf '%s' "$OUT" | jq -r '.what')" = "fix worker" ] && [ "$(printf '%s' "$OUT" | jq -r 'has("write_seat")')" = false ] \
   && grep -qxF "seat_routing drain_fix provider=claude source=default cwd=$C_ROOT" <<<"$ds_start_err" \
   && grep -q 'resolve-routing.sh seat drain_fix gave no answer' <<<"$ds_start_err"; then
  ok "DS: a resolver that prints nothing ⇒ provider=claude source=default, the gap named on stderr, no write_seat"
else no "DS: no answer ⇒ $(printf '%s' "$OUT" | jq -c '{what, write_seat}' 2>/dev/null) err '${ds_start_err:0:200}'"; fi
setup_case "$FIX/converged-ready"; : > "$C/ds.outs"; : > "$C/ds.errs"; DS_STATE="$C_ROOT"
ds_answer dsstub m2 route_flag "" fallback_to_default
DRV_ROUTING_CMD="$(ds_count_cmd)" DRV_SEAT_DIR="$DS_SD" ds_drv --start drain; ds_start_err="$ERR"
DRV_ROUTING_CMD="$(ds_count_cmd)" DRV_SEAT_DIR="$DS_SD" ds_drv --result "$GOOD"
if [ "$(printf '%s' "$OUT" | jq -r '.write_seat.source // empty')" = route ] \
   && grep -qxF "seat_routing drain_fix provider=dsstub source=route cwd=$C_ROOT" <<<"$ds_start_err"; then
  ok "DS: SOURCE route_flag ⇒ source route, on the stderr line and in write_seat"
else no "DS: route_flag ⇒ $(printf '%s' "$OUT" | jq -c '.write_seat' 2>/dev/null) err '$(grep '^seat_routing' <<<"$ds_start_err")'"; fi

# 8 — a routed seat whose LOOMWRIGHT_DRAIN_SEAT_DIR is not an absolute dir gets the driver's own dir; when that
# mktemp fails too, `start` fails as a helper (exit 1, nothing printed) and the next no-result call retries it
setup_case "$FIX/converged-ready"; : > "$C/ds.outs"; : > "$C/ds.errs"; DS_STATE="$C_ROOT"
ds_answer dsstub m1 config "" strict
DRV_ROUTING_CMD="$(ds_count_cmd)" DRV_SEAT_DIR="relative/dir" DRV_TMPDIR="$C/no-such-tmp" ds_drv --start drain
ds_rc1="$RCV"; ds_out1="$OUT"; ds_err1="$ERR"
mkdir -p "$C/tmp2"; DS_TMP="$(cd "$C/tmp2" && pwd -P)"
DRV_ROUTING_CMD="$(ds_count_cmd)" DRV_SEAT_DIR="relative/dir" DRV_TMPDIR="$DS_TMP" ds_drv
DRV_ROUTING_CMD="$(ds_count_cmd)" DRV_SEAT_DIR="relative/dir" DRV_TMPDIR="$DS_TMP" ds_drv --result "$GOOD"
if [ "$ds_rc1" = 1 ] && [ -z "$ds_out1" ] && grep -q 'mktemp -d under .* failed' <<<"$ds_err1" && ! grep -q '^seat_routing' <<<"$ds_err1" \
   && case "$(printf '%s' "$OUT" | jq -r '.write_seat.prompt_file // empty')" in "$DS_TMP"/loomwright-drain-seat-rh-*/drain-fix-prompt.md) true ;; *) false ;; esac \
   && [ "$(ds_seat_lines "$C/ds.errs")" = 1 ]; then
  ok "DS: a non-absolute LOOMWRIGHT_DRAIN_SEAT_DIR ⇒ the driver's own dir; a failed mktemp ⇒ start exits 1 with no line, the retry resolves once"
else no "DS: seat dir fallback ⇒ rc1 $ds_rc1 err1 '${ds_err1:0:160}' then $(printf '%s' "$OUT" | jq -c '{what, write_seat}' 2>/dev/null)"; fi
rm -rf "$DS_SD"
