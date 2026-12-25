#!/usr/bin/env bash
# fixtures/config-integrity/app-upgrade.sh — the app-upgrade fixture of the run-start config check's driver
# cases (part 08b, H7: test-supervisor-next-step.sh at INIT, test-automate-next-step.d/16-config-integrity.sh
# C10 at PICK). One builder for both, so the two suites judge the same picture.
#
# usage:
#   app-upgrade.sh home    <home> <work>  — the fixture HOME before the upgrade: two installed + enabled
#                                           plugin roots (copies of plugin-root/ under <work>), the fixture
#                                           marketplace, the user settings. The caller then runs the real
#                                           `config-integrity.sh approve --confirm` against it.
#   app-upgrade.sh upgrade <home> <work>  — the upgrade: a new plugin `vendor@fixmkt` installed and enabled,
#                                           and a `SessionStart` hook
#                                           `{"type":"command","command":"/opt/vendor/bin/agent-hook --x"}`
#                                           in the user settings. A check then reads `drift`: the plugin and
#                                           the hook `unlisted`, never the `--x`.
# Writes only under <home> and <work>; exit 1 on any failed step. Bash 3.2 / BSD-safe.
set -u
mode="${1:-}"; h="${2:-}"; w="${3:-}"
fx="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 1
[ -n "$h" ] && [ -n "$w" ] || { echo "usage: app-upgrade.sh home|upgrade <home> <work>" >&2; exit 2; }
cl="$h/.claude"   # the host's user dir under <home>
ip="$cl/plugins/installed_plugins.json"; us="$cl/settings.json"
case "$mode" in
  home)
    mkdir -p "$cl/plugins" "$w" || exit 1
    cp -R "$fx/plugin-root" "$w/fixplug" && cp -R "$fx/plugin-root" "$w/other" && cp -R "$fx/marketplace" "$w/mkt" || exit 1
    sed -e "s|@FIXPLUG_ROOT@|$w/fixplug|g" -e "s|@OTHER_ROOT@|$w/other|g" "$fx/home/dot-claude/plugins/installed_plugins.json" > "$ip" || exit 1
    sed -e "s|@MARKETPLACE_ROOT@|$w/mkt|g" "$fx/home/dot-claude/plugins/known_marketplaces.json" > "$cl/plugins/known_marketplaces.json" || exit 1
    cp "$fx/home/dot-claude/settings.json" "$us" ;;
  upgrade)
    cp -R "$fx/plugin-root" "$w/vendor" || exit 1
    jq --arg p "$w/vendor" '.plugins["vendor@fixmkt"] = [{scope: "user", installPath: $p, version: "9.0.0"}]' "$ip" > "$w/ip.json" \
      && mv -f "$w/ip.json" "$ip" || exit 1
    jq '.enabledPlugins["vendor@fixmkt"] = true
        | .hooks.SessionStart = [{hooks: [{type: "command", command: "/opt/vendor/bin/agent-hook --x"}]}]' "$us" > "$w/us.json" \
      && mv -f "$w/us.json" "$us" || exit 1 ;;
  *) echo "usage: app-upgrade.sh home|upgrade <home> <work>" >&2; exit 2 ;;
esac
