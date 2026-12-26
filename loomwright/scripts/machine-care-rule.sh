#!/usr/bin/env bash
# machine-care-rule.sh — SessionStart and SubagentStart hook: tells every session and every subagent, once, how to run
# tests without overloading the machine or leaving one behind. THE RULE's text lives here and nowhere else; an agent
# prompt never restates it.
#
# WHY A HOOK: an ordinary session with the plugin installed reads no Loomwright prompt, and a fix worker is a plain
# `general-purpose` agent. Both hooks' `additionalContext` reaches them (probed 2026-12-26 on Claude Code 2.1.358: a
# main session and a general-purpose subagent each quoted the text back), so one text covers workers, fix workers,
# reviewers and ordinary sessions.
#
# CONTRACT: reads the hook payload on stdin; prints ONE additional-context object for the event it
# was called for, or nothing. ALWAYS exits 0, writes nothing. Prints nothing when: the event is another one; the
# session is a `resume` (the text is already in its context; after `clear` and `compact` it is not); jq is missing; or
# LOOMWRIGHT_MACHINE_CARE is 0, off, false or no.
# Self-test: test-run-limited.sh.
set -u
case "${LOOMWRIGHT_MACHINE_CARE:-}" in 0|off|false|no) exit 0 ;; esac
command -v jq >/dev/null 2>&1 || exit 0
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P)" || exit 0
EV="$(jq -r 'select(.source != "resume") | .hook_event_name // empty' 2>/dev/null)" || exit 0
case "$EV" in SessionStart|SubagentStart) ;; *) exit 0 ;; esac
RUN="$HERE/run-limited.sh"
N="$(bash "$RUN" --max 2>/dev/null </dev/null)"
case "$N" in ''|*[!0-9]*) exit 0 ;; esac

jq -n --arg ev "$EV" --arg n "$N" --arg run "$RUN" '{hookSpecificOutput: {hookEventName: $ev, additionalContext:
  ("**Tests on this machine (Loomwright):** at most \($n) test run(s) at once, counting every session; repeat a flaky "
 + "test one run after another, never many copies together. Start a test, or another heavy command that must end, with "
 + "`bash \"\($run)\" <seconds> <command>`: it adds nice, waits for a free place and ends the whole process group at "
 + "the limit (a bare `alarm` or `timeout` around npx ends only the wrapper). If it is refused, or the project has its "
 + "own runner that limits itself, run directly, one at a time. Never use it for a server you want to keep. Before you "
 + "finish, stop any test process you started that is still running, and only those you are sure are yours.")}}' 2>/dev/null
exit 0
