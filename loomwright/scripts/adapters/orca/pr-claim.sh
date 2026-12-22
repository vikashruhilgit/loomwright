#!/usr/bin/env bash
# pr-claim.sh (adapters/orca) — the setting NAMES the usage-budget adapter in this directory reads, and
# nothing else. The PR claim itself is core: scripts/pr-claim.sh (spec: docs/PR_CLAIM.md). This stub
# keeps the `seams` query the budget adapter (usage-budget.sh `load_pr_seams`) and its suite
# (test-usage-budget.sh) read, byte for byte, until the usage-budget item
# (2026-12-04-082908-the-usage-budget-answers-from-an-owner-set-command.md) removes that reader; the
# claim no longer reads any of these names.
#
# USAGE:
#   pr-claim.sh seams    six fixed `key=value` lines, no GitHub call, exit 0: env_cli, env_checkout,
#                        env_dev_bot and env_merge_bot (the four settings variable NAMES, never their
#                        values), claim_step_rel (a path relative to a checkout) and guard_marker (the
#                        trailing marker of a hook command). Anything else: usage on stderr, exit 2.
#
# Self-test: test-usage-budget.sh (legs S and L). Portability: bash 3.2, BSD + GNU.

set -u
export LC_ALL=C

ENV_CLI_NAME='ORCA_CLI_COMMAND'
ENV_CHECKOUT_NAME='LOOMWRIGHT_ORCA_CHECKOUT'
ENV_DEV_BOT_NAME='LOOMWRIGHT_ORCA_DEV_BOT'
ENV_MERGE_BOT_NAME='LOOMWRIGHT_ORCA_MERGE_BOT'
CLAIM_STEP_REL='cli/lib/cli/src/claim-step.js'
GUARD_TAG='# loomwright-claim-guard'

if [ "$#" -eq 1 ] && [ "$1" = seams ]; then
  printf 'env_cli=%s\nenv_checkout=%s\nenv_dev_bot=%s\nenv_merge_bot=%s\nclaim_step_rel=%s\nguard_marker=%s\n' \
    "$ENV_CLI_NAME" "$ENV_CHECKOUT_NAME" "$ENV_DEV_BOT_NAME" "$ENV_MERGE_BOT_NAME" "$CLAIM_STEP_REL" "${GUARD_TAG#\# }"
  exit 0
fi
printf 'usage: pr-claim.sh seams   (the PR claim is scripts/pr-claim.sh)\n' >&2
exit 2
