#!/usr/bin/env bash
# automate-lanes.sh — lane lifecycle for `/automate --parallel N` (parallel-automate/05).
#
# A LANE is a local clone of the primary checkout at `<primary>-lanes/<parent_run_id>/L<n>/` that runs
# the ordinary per-item `/automate` loop for ONE item, headless (`claude -p`), with a question channel
# (lane shape A + relay). One coordinator in the primary creates, launches and removes lanes through
# this script. Without `--parallel` nothing here is ever called. `--parallel 1` is SINGLE-LANE MODE
# (twin-remediation/08b): each Queue item runs in ONE fresh lane (a new lane number every time) that
# parks `awaiting_merge` like a sequential item — no wave, no wave PR (skills/automate-loop/lanes.md
# "Single-lane mode").
#
# Usage (standalone: `bash automate-lanes.sh <subcmd> ...`):
#   lane-create <parent_runfile> <item> <n> [--parallel N] [--max-tokens T] [--cheap]
#        clone + origin-before-fetch + meta pull + carried configs + lane.json + one-line backlog + relay hooks.
#        --cheap (the coordinator's own --cheap) writes `"cheap": true` into lane.json (absent otherwise):
#        every `/loomwright:automate` command lane-launch sends the lane — launch and --resume-run — then
#        carries --cheap, and the in-lane automate-next-step.sh reads it too, so a resume keeps the profile;
#        `lane-launch --no-cheap` (any form) removes it from lane.json before it spawns.
#        n is the lane's identity across the WHOLE run (every wave, re-run lanes included), not the
#        parallel count: every caller takes n in 1..99 and a number already in the lane table (live,
#        removed or abandoned) is refused (`refused — lane L<n> already used in this run`), nothing
#        created; N stays 1..10, and omitting --parallel (N defaults to n) needs n ≤ 10.
#        An explicit `--parallel 1` (single-lane mode) writes `"single_lane": true` into lane.json and
#        makes --max-tokens T a WHOLE-RUN ceiling: SPENT = every table lane's ledger TOTAL
#        (a removed lane's from its parent `fleet closeout: <lane> tokens TOTAL=<n>` line) ⇒ refused
#        `token_ceiling total=<SPENT> max=<T>` / `token_ceiling ledger_unreadable`, else max_tokens = T − SPENT
#   lane-launch <lane_dir> --owner-command '<cmd the owner typed>' [--resume-run <run_id> [--owner-note-file <path>] | --continue]
#        [--without-gate-optout] [--no-cheap]
#        --owner-note-file: the owner's free-text note for the lane, a FILE (UTF-8, not blank, <= 8 KiB; never stdin),
#        queued in <lane>/.supervisor/inbox/owner-notes/ once the gate passed; the lane's driver records it verbatim
#        and consumes it once on --resume. `NOTE_QUEUED — <lane> — <id>` on success; undeliverable ⇒ first line
#        `lane-launch: NOTE_UNDELIVERED — <lane> — no_such_lane|lane_running|run_done|note_invalid|needs_resume_run — …`,
#        exit 5, nothing spawned; a launch refused otherwise keeps its line and exit code + `… — not_launched — …`
#        detached headless launch (or resume by run id — in the lane's LAST session, a fresh one only
#        when that cannot be resumed — / fixed decision-free continue message); see "Gate opt-out carry"
#        Host mode with LOOMWRIGHT_HOST_STATE_DIR set: the session gets its OWN <dir>/lane-<lane run id>
#        (_lanes_host_state; phase-launch on a lane checkout too), chosen at the lane's FIRST launch and recorded
#        (<parent>.<lane>.host-state below); every later launch reuses the recorded dir from any coordinator
#        session, re-checked; unresolvable or failing the check ⇒ refused, never the shared dir. Each launch then
#        seeds that dir's state.md (build-state.sh --seed) before the session starts
#   lane-launch <lane_dir> --host-denied '<reason>'      record a host-refused spawn as blocked_launch
#   lane-note <lane_dir> --note-file <path> [--id <caller id>]   the owner's note for a lane that is WORKING: queued without
#        touching its session, handed to the lane when its current step ends; its PR does not merge through the gate
#        before the lane has reported back. `lane-note: NOTE_QUEUED — <lane> — <id> — …` (exit 0; the same --id again
#        answers with the first note) · `ALREADY_MERGED — <lane> — <pr>` (6) · `NOTE_UNDELIVERED — <lane> —
#        no_such_lane|note_invalid|id_invalid|id_reused|run_done|question_pending|not_running|driver_too_old|
#        lane_busy|merge_in_progress|merge_state_unreadable|inbox_unwritable|queue_failed — …` (5). Starts nothing, so no
#        owner command (notes.sh)
#   relay-hook                                           PreToolUse / PermissionRequest hook (stdin: hook JSON)
#   lane-answer <lane_dir> <tool_use_id> --owner-command '<cmd>' [--via <client>] [--answered-by <who>] [--without-gate-optout]
#        [--answer <label> [--note-file <path>] [--selection <n,m>] | --answers-file <path>]
#        the answer: --answer (question "0"; the note read from --note-file), or --answers-file (a file holding the JSON
#        below), else stdin: {"answers":{"0":"<label>"},"note":"<optional free text>"} — the flags need no pipe or
#        redirect (a host's command gate may refuse both); --answer with --answers-file, --note-file without
#        --answer, or an empty --note-file, is refused; validates, records, resumes
#        (HELD, or BLOCKED on a missing gate opt-out ⇒ the validated answer is kept coordinator-side,
#        the lane reads answer_pending)
#        a typed answer ("Other"): {"other":{"<n>":"<text>"}} for a question `answers` picks nothing for; control
#        characters but newline and tab removed, refused blank or > 2000 chars; delivered as that question's answer
#        AUT-DISMISS `Fix selected on this PR`: the picks as --selection "1,3" (beside --answer) or "selection":[1,3]
#        (else a numbers-only note), checked against the lane driver's pending draft list; none ⇒ refused
#        --answered-by: who chose — `owner`, or a host's agent (`manager, auto mode`). It is kept in the answer file
#        (`answered_by`) and the lane is told; left out, the lane is told that who answered is not known
#        AUT-OPTOUT (owner-only; refused without --answered-by owner, a typed answer is refused):
#        `Relaunch with the opt-out` resumes the lane once with LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 in that child's env
#        only (no .gate-optout fact, nothing stored: the next launch runs without it, unblocked) and appends one
#        `gate opt-out: <lane> relaunched once …` line to the coordinator run file; refused with --without-gate-optout
#   lane-answer <lane_dir> --deliver-pending --owner-command '<cmd>' [--without-gate-optout]
#        deliver a kept answer (the poll; lane-wait reports `deliver <lane> <id>` once admission allows it);
#        takes no answer of its own: --answer, --answers-file, --note-file or --answered-by is refused (stdin is never read)
#   lane-answer <lane_dir> scope_hold --owner-command '<cmd>' [--via <client>] [--answered-by <who>] [--without-gate-optout]
#        [--answer <label> [--note-file <path>] | --answers-file <path>]
#        the answer as above (--answer, --answers-file, else stdin {"answers":{"0":"<label>"}}); the owner's answer to the scope re-gate question --inbox lists for a
#        held lane (LP-SCOPE / AUT-OVERLAP): re-checks, accepts only that question's labels, runs the matching
#        lane-scope-decide with its --gate (scope.sh _lanes_scope_answer); --without-gate-optout reaches its relaunch;
#        --answered-by names who chose: the parent line reads `<lane> owner answered <gate>: <label> (via <client>)`
#        for `owner`, `<lane> answered <gate>: <label> (by <who>, via <client>)` for another (a host's agent:
#        `manager, auto mode`), and claims no one (no `owner`, no `by`) when it is left out
#   lane-answer <lane_dir> no_pr_stop --owner-command '<cmd>' [--via <client>] [--answered-by <who>]
#        [--answer <label> | --answers-file <path>]
#        the answer to the AUT-NOPR question --inbox lists for a lane that stopped with no PR: Defer ⇒ lane-scope-decide
#        defer, Drop ⇒ drop (stop-question.sh _lanes_stop_answer)
#   lane-remove <lane_dir> [--stop] [--abandon]          guarded removal (salvages first); --abandon on a
#        `gone` lane stamps ABANDONED and pushes the lane's metadata through trail-pr's evidence gate;
#        an unpushed-metadata refusal names the paths (`meta-sync.sh status --paths`); --stop ends the driver, then
#        the lane's phase session (phase.sh _lanes_phases_end; so does a TERM to the lane's _lane-run wrapper alone),
#        and a plain lane-remove refuses while either runs; on a single-lane
#        parent (`## Run Config` `- parallel: 1`) it first appends `fleet closeout: <lane> tokens TOTAL=<n>`
#        to the parent `## Progress` unless that lane already has one
#   lane-convert-ready <lane_dir> [--hand-merged]        wave end: ready_for_release → awaiting_merge, then
#        push the lane's metadata (non-claim files by exact list + trail-pr's evidence-gated list); a
#        re-run once the PR merged first runs `closeout … --no-trail` inside the lane (the done stamp),
#        then, branch mode only, `finalize-empty` on the lane's run file (`## Status: done`);
#        --hand-merged (fleet-closeout's hand-merged step) also closes out an `escalated` / `failed` /
#        `drain_died` park or a dead lane's `running` run file whose PR the owner merged by hand
#   fleet-closeout <parent_runfile>                      wave close, stepwise + idempotent (re-run on every
#        coordinator --resume): meta pull · per-lane backstop (lane-convert-ready on a merged lane) ·
#        parent Queue check-off · primary sync · lane-remove · lanes dir, leaks, main health, then — Queue
#        empty — the parent finalize (`## Status: done`, wave line cleared, trail-pr --reason done) and the
#        lock release; a single-lane parent also gets `fleet closeout: <lane> tokens TOTAL=<n>` per lane,
#        written BEFORE that lane's lane-remove; a lane whose PR the owner merged by hand while it was
#        parked escalated / failed / drain_died or dead is closed out the same way (`hand-merged — …`),
#        or held for the owner (`human — <lane> AUT-MERGED: …`) when the merged head leaves lane commits out
#   lane-base-check <parent_runfile>                     READ-ONLY, per-PR mode (`wave_mode: off`) only: one
#        `re-pass — <lane> <pr> is <k> commit(s) behind <base> — lane-launch … --resume-run <run_id>` line per
#        lane parked awaiting_merge on an older base (GitHub compare behind_by), or a `re-pass — <lane> <pr> head moved on
#        the forge …` line per lane parked awaiting_merge / escalated (head-tied check cause) whose PR head moved on
#        GitHub past its checkout (compare <HEAD>...<head> `ahead`, behind_by 0), `current —` / `unknown —`
#        otherwise, then `<n> to re-pass`; never launches, fetches, merges or pushes
#   lane-fill <parent_runfile> [--max N] [--write|--starts|--json] after every fill: `running K of N lanes`, then one plain-words
#        reason per slot that runs no lane (held, the owner's card, same files as <lane>, waiting on <item>, no
#        Touches, only K items left …) and whether it is fixable; --write records the line on ## Progress (only
#        when it changed) and in <run_id>.fill.json, which lane-status --json shows as `fill` (fill.sh); --starts
#        (read-only) prints only `lane-fill: start <item>` per item that can start now and holds no lane; --json
#        (read-only, the cockpit report `fill-plan`) prints the same reading computed now as ONE object, plus a
#        reason for every unchecked Queue item (docs/result-schemas/lane-fill-json.md), fail-SAFE `unknown`, exit 0
#   lane-parallel <parent_runfile> --lanes <N> --owner-command '<cmd>' [--via <client>] [--lock-wait S]   the OWNER changes a
#        live per-PR run's lane count (2..10): rewrites `## Run Config`'s `- parallel:` line, one `lane-parallel:
#        <old> → <new> by owner` Progress line, a raise fires auto-resume `parallel_raised`; a lower stops no lane.
#        Refuses (exit 3, nothing written) in_run, not_a_run_file, invalid_count, run_finished, not_lanes_run,
#        single_lane_run, wave_run, run_busy; no owner command ⇒ BLOCKED (fill.sh)
#   parallel-resolve [--flag <N>] [--root <dir>]   READ-ONLY: the lane count a NEW `/automate` run takes —
#        `parallel-resolve: <N> (source: flag)` for the run's own --parallel (`none — --parallel 0 asks for a
#        sequential run (source: flag)` for 0, the profile unread), else `<N> (source: profile)` when the
#        automation profile's `parallel` is 2..10 and its `wave` is off, else `none — <why>` (a lane reads none) (fill.sh)
#   lane-catchup <lane_root> [--base <branch>]           READ-ONLY on the lane's branch: the catch-up check a lane's
#        GATE runs before its READY park — fetch origin/<base>, merge it into a throwaway worktree of HEAD, run the
#        project's cheap checks (`scripts/ci-local.sh --list`'s `early:` entries) there; ONE line, exit 0:
#        `current — …` | `behind — <k> commit(s) … the merge is clean; …` | `conflict — … conflicts in <files>` |
#        `red — <tree>: <entry> — <FAIL lines>` | `unknown — <why>` (fail CLOSED at the gate)
#   lane-handmerge-decide <lane_dir> close|keep          the owner's AUT-MERGED answer for a held hand-merged
#        lane: close ⇒ a verified `git bundle` of the left-out commits under <primary>-lanes/<parent>/salvage/
#        (nothing pushed) and the next fleet-closeout closes the lane out; keep ⇒ the lane stays open
#   run-owner-note <parent_runfile> --note-file <path>   record the owner's reply to a coordinator run on its ## Progress
#        (verbatim, one JSON string; untrusted owner input) and, when it names ONE `--wave-branch <b>`, an `owner ruling:
#        wave_branch <b>` line the wave resolver reads until the next `wave built:` (wave.sh). RECORDED / refused lines
#   run-owner-rulings <parent_runfile> [--json]          READ-ONLY: the owner's standing notes and wave-branch ruling
#   wave-plan <parent_runfile> [--wave-branch <name>]    READ-ONLY: prints the operator's wave-branch
#        integration commands (one `git merge --no-ff <head sha>` per lane) and the conflict rules;
#        the preview / manual fallback of automate-wave.sh `wave-build`, which runs those same steps
#   lane-info [--root <dir>]                             print .supervisor/lane.json (exit 1 when absent)
#   init-check --parallel N [--auto-merge]               INIT refusals: `ok` | `sequential` (N = 0: a sequential run,
#        no lanes INIT, the profile's parallel default ignored; exit 0) | `refuse: <reason>` (exit 1):
#        parallel_out_of_range (N > 10) · N = 1 only: single_lane_requires_branch_mode (setup-memory.sh mode,
#        --root = this checkout's top level, must print `on <branch>`) · --auto-merge only:
#        merge_disabled_by_profile (profile merge: never), auto_merge_with_wave (N > 1 and the profile's wave not off)
#   lane-park [--root <dir>]                             READ-ONLY: the READY park a run writes here, one line,
#        exit 0: `awaiting_merge` (no lane.json — not a lane — or `"single_lane": true`, or `"per_pr": true`:
#        per-PR mode) | `ready_for_release`
#        (any other lane.json, an unreadable one included: the park that arms no watcher)
#   lane-drain-check <lane_dir>                          READ-ONLY drain guard at a lane's park, one line, exit 0:
#        `drain-guard: ok — …` | `drain-guard: violation — <reason>` (a dispatch marker for the lane's PR,
#        0 or ≥ 2 owned drains / ≥ 2 fix-now re-drains after the LAST `picked`, a config backup) |
#        `drain-guard: unknown — <reason>` (fail SAFE)
#   pick-guard <automate_dir>                            PICK guard: `ok` | `refuse: live_lane <run_id> <lane>`
#   branch-check <lane_dir> <branch>                     remote branch-name check: prints the name to use
#   lane-status [<parent_runfile>] [--json] [--watch] [--refresh-readiness] [--keep-awake] [--verbose]
#        default: the header line plus one line per lane (state, item, PR, path); --verbose (and --watch)
#        adds wave PRs, the policy-answer digest, steps, progress, last 3 actions, questions, CI slot,
#        readiness, machine and keep-awake lines; both plain views end with one `backlog:` pointer line;
#        --json also carries the parent run's run_status / active / park_reason / hold / fill
#        --json gives every lanes[] object `end`: why a removed / abandoned lane that did not land ended, and its item's
#        fate (ended.sh); null for every other lane
#        --json --scope adds `scope` to every lanes[] object: a live lane's declared and changed files, network-free
#        (overlap.sh); null for a lane that is not live
#   lane-status [<parent_runfile>] --inbox [--json]      every lane's pending HUMAN questions, one list,
#        oldest asked_at first (a policy-answered question has an answer file, so it is not listed)
#   lane-status [<parent_runfile>] --leaks [--snapshot]  Validation 5 leak check vs the wave-start snapshot
#   lane-status [<parent_runfile>] --resources [--json] | --tokens  latest fleet.log line + peak | per-lane + parent tokens
#   lane-status --list [--json] [--root <dir>] [--all]   every coordinator run under <root> (default: the
#        current directory), newest first: running / paused only, every one with --all
#   lane-feed <lane_dir|L<n>> [--follow]                 readable narration of the lane's stream log
#   lane-readiness <lane_dir|L<n>>                       write <run_id>.merge-readiness.md (advisory, never merges)
#   validation-runnable <runfile> <item> <n>   READ-ONLY: can running-system step <n> run on the branch before
#                     merge? `yes — V<n> <title>: <command>` / `no — …` from the step's own text (readiness.sh)
#   validation-gate <runfile> <item> <pr_url> [--waive <n> --words <text>]   READY-park gate (lane AND
#        sequential; PR-body evidence, else a declared `Verdict: PASS for <item-stem> Validation <n>` line in a
#        [<pkg>/]docs/evidence/*.md file the PR changes — unlabelled only in a file it ADDED, another item's line
#        ignored, a stem shared across folders shares a label): `none` | `ok` | `waived` |
#        `unrun — V<n> <title>: <evidence>` (fail CLOSED, exit 0);
#        --waive records an interactive owner's waiver as one ## Progress line (refusal exit 1)
#   lane-park-notify <runfile>                           the ready_for_release park's ONE notify step: desktop +
#        `automate_ready_for_release` webhook (fail-SAFE) + one ## Progress line naming each channel's real outcome
#   lane-wait <parent_runfile> [--interval S] [--timeout S]   the coordinator's lane watcher: blocks,
#        token-free, until a lane needs the owner (a new pending question, or a lane entering any state
#        that is neither live nor coordinator-driven — a park / failure state, an unknown one included),
#        prints one `lane-wait: …` line per event and exits 0 — run it as a BACKGROUND
#        command so its exit wakes the coordinator session to relay; read-only except its seen ledger
#        and its liveness marker (the Stop hook guard-lane-wait-armed.sh reads the marker)
#   phase-check                                          READ-ONLY, one line, exit 0: `phase-check: ok` |
#        `phase-check: unavailable — <reason>` (fail CLOSED) — can this checkout run fresh phase sessions
#   phase-launch <runfile> <launch-pad|supervisor|drain> --owner-command '<cmd>' --coordinator-session <sid>
#        -- <phase prompt>                               one item phase as its own detached headless session;
#        no owner command ⇒ BLOCKED (exit 3, no process)
#   phase-wait <runfile> <phase> [--timeout S]           `phase-wait: done|running|question|died — …`
#        (exit 0 / 3 / 5 / 6)
#   phase-answer <runfile> <phase> <tool_use_id> --owner-command '<cmd>' [--answered-by <who>] [--answer <label> [--note-file <path>] |
#        --answers-file <path>] (neither: stdin {"answers":{…},"note":"…"}; the flags exactly as lane-answer's);
#        validates like lane-answer, records, resumes the SAME session (phase.sh header: the whole contract)
#   scope-outside <item> <brief> [--root <dir>]          READ-ONLY: the brief's paths outside the item's Touches
#        (Launch Pad's LP-SCOPE list): `inside` | `unknown` | `outside <n>` / `unreadable <n>` then one path per
#        line (exit 0); exit 1 on usage / an unreadable brief (scope.sh header: the whole contract)
#   scope-diff <item> --base <ref> [--root <dir>]       READ-ONLY: the scope fence's rule on a local branch — every
#        `git diff --name-only --no-renames <ref>...HEAD` path changelog.d/ or inside the item's Touches ⇒ `scope-diff:
#        inside (<N> files)`, else `outside — <paths>` / `unreadable — <why>` (exit 0; scope.sh: the whole contract)
#   lane-scope-check <lane_dir|L<n>>                    READ-ONLY scope re-gate of a lane held `scope_hold` (an N > 1
#        lane parks it after its Launch Pad save): its declared set vs every other live lane of the wave — `unreadable
#        — …` / `overlap — <file> shared with <lane> (…)` lines and its requirement read (`drift — <item> changed since
#        the brief was saved (<old>..<new>)` / `unreadable — requirement …`), else `clear`; then `widening — <path>`
#        lines (exit 0)
#   lane-append-files <lane_dir>                        READ-ONLY: the owner's `append_files` this lane may share (a lane
#        of a `wave_mode: off` run only), one path per line; nothing when not a lane, a wave run, no list or an
#        unreadable profile (exit 0 — empty means no exemption); Supervisor's PRE-FLIGHT SYNC route reads it
#   lane-scope-decide <lane_dir|L<n>> <continue|serialize|defer|drop|revise> [--after L<m>]
#        [--gate AUT-OVERLAP|LP-SCOPE|AUT-DRIFT]... [--owner-command '<cmd>']   the owner's re-gate answer: release +
#        `lane-launch --continue`, serialize after L<m> (fetches its exact PR head and prints the merge; refuses a wait
#        cycle or an ended lane), defer to the next wave, drop (LP-SCOPE Stop: checked off # skipped), or re-plan;
#        AUT-DRIFT answers a changed requirement (scope.sh header)
#   lane-req-drift <lane_dir>                            READ-ONLY: the lane's requirement now vs the version its brief
#        was planned from — ONE line `same <v>` | `accepted <old>..<new>` | `drift <old>..<new>` (<old> `unrecorded`
#        when none was recorded) | `unreadable — <why>` (exit 0); exit 1 on usage / not a lane (drift.sh header)
#   lane-req-version <lane_dir>                          the version of the lane's own requirement copy (12 hex), exit 0;
#        exit 1 when it cannot be read (drift.sh header)
#   lane-req-carry <lane_dir> [--saved]                  READ-ONLY: the `requirement version <v12|unrecorded> planned from <item>` line
#        a re-pick that resumes a checkpointed run writes again (with its accepted pairs), or nothing (exit 0); exit 1 on
#        usage / not a lane / no item (drift.sh header). --saved: the line for the item's last save (the driver's
#        brief-resume after a released scope hold)
#   merge-overlap <pr> [--repo <owner/name>] [--root <primary>]... [--json] [--budget <s>]   READ-ONLY (D80): the PR's
#        files vs every live lane's declared ∪ changed files, for waves on the PR's base found through the live-wave
#        index or --root; `overlap — …` / `unreadable — …` / `stale — …` lines and one summary line, or
#        MERGE_OVERLAP_JSON v1 with --json (exit 0); exit 1 on usage (overlap.sh header)
#   merge-overlap-policy get [--repo <owner/name>] [--json] | set <warn|refuse|off> [--simple-max-files N]
#        [--simple-max-hunks N] [--simple-max-hunk-lines N] [--repo <owner/name>] --owner-command '<cmd>' | accept <pr> …
#        the owner's per-repo merge-overlap policy (its mode and its line between a simple and a complex conflict);
#        set and accept are its writers, BLOCKED (exit 3) with no owner command
#   merge-overlap-index [--repo <owner/name>] [--open --root <primary> [--limit N] [--budget s]]   READ-ONLY (D80):
#        the live-wave index's entries, each `live` or `stale` with why; with --open, the open PRs into each live wave's
#        base under <primary> that share a file with one of its lanes (for /janitor; overlap.sh header)
#   merge-overlap-landed <checkout> [--head <rev>] [--base <branch>] [--files <a,b>] [--label <text>]   READ-ONLY,
#        network-free (D80): the first-parent commits on origin/<base> since <head>'s merge-base that share its files,
#        by PR number — ONE `<base> moved under <label>: …` line (wave-build's merge_conflict stop carries it)
#
# Files (all paths derived; nothing hard-coded):
#   <lane>/.supervisor/lane.json        D2 marker — the ONE marker lane-create writes (plus the copied
#                                       configs, the intake `lane-backlog.md`, and the relay-hook entries
#                                       merged into `<lane>/.claude/settings.local.json`). After launch the
#                                       coordinator writes into the lane only the exceptions listed in
#                                       docs/ARCHITECTURE_CONTRACTS.md §"Lanes", row `Single write`
#                                       (the one list — never restated here).
#                                       lane.json carries `policy`: lane-policy.sh `resolve`'s object, run in
#                                       the PRIMARY at lane-create (the rules stamp is per clone), or null;
#                                       and `"single_lane": true` (appended last) ONLY from an explicit
#                                       `--parallel 1` — absent otherwise, never inferred from `parallel`;
#                                       and `"per_pr": true` ONLY in an N > 1 lane whose parent records
#                                       `- wave_mode: off` in `## Run Config` (per-PR mode). The FIRST
#                                       lane-create of an N > 1 run (an empty lane table) writes that line
#                                       once when the automation profile's `wave` key reads `off`
#                                       (automation-profile.sh, user scope), with one `wave mode: off …`
#                                       Progress line; no line means wave mode, so a run never flips mid-way.
#   <lane>/.supervisor/automate/<run_id>.closeout-leftover   lane-convert-ready's close-out leftover marker
#                                       (line 1: the leftover); fleet-closeout reports it `human —`, lane-remove
#                                       refuses while it exists; removed by a later complete closeout or by hand
#   <lane>/.supervisor/inbox/questions/<tool_use_id>.json   written by relay-hook (the lane's own hook)
#   <lane>/.supervisor/inbox/questions/superseded/<tool_use_id>.json   an abandoned question, moved there by
#                                       relay-hook when the lane asks a newer one (+ `superseded_by`,
#                                       `superseded_at`); kept as the record, never pending, never answerable
#   <lane>/.supervisor/inbox/owner-notes/<id>.json          written by lane-launch --resume-run --owner-note-file or
#                                       lane-note (the owner's note, verbatim; never an owner command); the lane's
#                                       driver moves it to handed/, consumed/ or rejected/, a close-out to closed/
#                                       (automate-helpers.d/owner-notes.sh names the folders)
#   <lanes root>/<lane>.takes-notes     lane-launch: this lane's driver looks for notes while it works (lane-note)
#   <lanes root>/<lane>.notes.json      a removed lane's notes, for lane-status and a repeated lane-note --id
#   <lane>/.supervisor/inbox/answers/<tool_use_id>.json     written by lane-answer (`source: "human"`, + `answered_by` when
#                                       it was told who chose), or by
#                                       relay-hook ITSELF — the lane's own hook, not the coordinator — for a
#                                       policy answer (`source: "policy"`, `policy_sha`, `gate`, `via: "policy"`)
#   <primary>/.supervisor/automate/<parent_run_id>.lanes    D6 lane table (TSV, untracked): lane, path, item,
#                                       run_id, pid, pid_start (`ps -o lstart=`), session_id (stream-json
#                                       `system/init`), state, last_launch_utc, blocked_reason. `-` = empty.
#   <primary>-lanes/<parent_run_id>/L<n>.stream.log         the lane's stream-json output (outside the lane)
#   <primary>-lanes/<parent_run_id>/L<n>.ended.json         why the lane ended (ended.sh): written by lane-scope-decide
#        defer / drop and lane-remove, read by lane-status --json's `end`
#   <primary>-lanes/<parent_run_id>/L<n>.died               written by the nohup wrapper when the process
#                                       exits with no terminal `result` line since its launch
#   <primary>-lanes/<parent_run_id>/L<n>.handmerge-hold     fleet-closeout's AUT-MERGED hold / the owner's
#   <primary>-lanes/<parent_run_id>/L<n>.handmerge-decision lane-handmerge-decide answer (handmerge.sh)
#   <primary>-lanes/<parent_run_id>/salvage/                lane-create / lane-remove salvage copies
#                                       (kept; with the L<n>.* logs it is excluded BY EXACT NAME from the
#                                       --leaks lanes-dir section, so a clean wave reads `leaks: none`)
#   <primary>/.supervisor/automate/<parent_run_id>.<lane>.answer-pending.json   a HELD lane-answer's
#                                       validated answers + note + via (never an owner command), and its
#                                       typed answers (`other`, as given; re-validated at delivery) when it has any
#   <primary>/.supervisor/automate/<parent_run_id>.memory-pressure   trip file (lane-sampler.sh); read only
#   <primary>/.supervisor/automate/<parent_run_id>.fleet.log         lane-sampler.sh samples; read only
#   <primary>/.supervisor/automate/<parent_run_id>.sampler           lane-sampler.sh --run-scoped's slot file
#                                       (`<pid>\t<start time>`, the run's one sampler; removed by it on exit); its
#                                       `.sampler.lock` (O_EXCL, taken over past a minute); `.sampler.log` the stderr
#                                       lane-launch appends (the only one of the three it writes)
#   <primary>/.supervisor/automate/<parent_run_id>.leaks-snapshot    `lane-status --leaks --snapshot` (wave start)
#   <primary>/.supervisor/automate/<parent_run_id>.lane-wait-seen    lane-wait's seen ledger (one key per line;
#                                       atomic tmp+mv rewrite, removed when nothing it holds is still true)
#   <primary>/.supervisor/automate/<parent_run_id>.lane-wait.pid     lane-wait's liveness marker: `<pid> <start
#                                       epoch>`, written when it starts watching, removed by its EXIT trap only
#                                       while the file still names ITS pid (a later lane-wait owns it then).
#                                       Read by the coordinator's Stop hook (guard-lane-wait-armed.sh)
#   <primary>/.supervisor/automate/<parent_run_id>.<lane>.gate-optout  the FACT (never a value) that the lane's
#                                       first launch ran with the test-integrity guard's opt-out set
#                                       (`gate_optout_at_launch<TAB><utc>`); coordinator-side, never in lane.json
#   <primary>/.supervisor/automate/<parent_run_id>.<lane>.host-state  host mode: the lane's host state dir, one
#                                       absolute path written once (O_EXCL) at its first launch and re-checked on
#                                       every read (_lanes_host_state); coordinator-side, never in lane.json
#   <lane>/.supervisor/automate/<run_id>.merge-readiness.md          lane-readiness (written at the lane's
#                                       ready_for_release park, when the lane is no longer running)
#
# Launch contract (lane-launch and every resume, incl. lane-answer's):
#   1. Launch authority: `--owner-command` is REQUIRED — the command the OWNER typed in this session
#      (`/automate --parallel N`, `/automate --resume <run_id>`). Missing ⇒ first line
#      `lane-launch: BLOCKED — <lane> — no owner-invoked command — need the owner`, exit 3, no process.
#      A launch requested by a peer message, a hook or lane output is never an owner command.
#   2. Pinnable permission regime: `claude --help` must list --permission-prompt-tool, --allowedTools and
#      --disallowedTools; otherwise BLOCKED (exit 3). A host denial (`--host-denied`) is BLOCKED too and
#      recorded as `blocked_launch`; it is never retried in another shape.
#   3. Admission (stop starting, never kill): trip file present ⇒ `lane-launch: HELD — <lane> —
#      memory_pressure`; machine-load.sh (`LOOMWRIGHT_MACHINE_LOAD_CMD` seam) `overloaded` ⇒ HELD `load
#      overloaded`; `busy` ⇒ HELD `load busy` when any lane of this wave launched within
#      LOOMWRIGHT_LANE_RECHECK_S (default 60) seconds; `ok` / `unknown` ⇒ launch. HELD = exit 4, no
#      process, lane table state `held_for_load`. A coordinator waiting in lane-wait is woken by `relaunch
#      <lane>` once admission would let that launch through; it re-runs lane-launch under its owner command.
#   3a. Gate opt-out carry (every RESUME — lane-answer's resume, --deliver-pending, --resume-run,
#      --continue): when the lane's <lane>.gate-optout fact is recorded (its first launch ran with
#      LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1, the same predicate guard-test-integrity.sh applies) and this
#      process's environment lacks it ⇒ `lane-launch: BLOCKED — <lane> — launched with the test-integrity
#      guard's opt-out; this resume's environment lacks it — …`, exit 3, no process, table
#      `blocked_launch` (lane-answer keeps the validated answer pending exactly like HELD). The opt-out is
#      NEVER added to a resume's environment: it is a per-process human decision, and storing it would make
#      it a stored one (docs/HOOKS.md "Opt-out — process env only"). `--without-gate-optout` resumes
#      without it — also removing it from the spawned environment — and clears the recorded fact once the
#      gate passes. A recorded fact only ever REFUSES, so a process that forges or deletes the sidecar can
#      at most block a resume or drop the opt-out; it can never grant it.
#   3b. Owner note (`--resume-run … --owner-note-file <path>` only): before the lock, the note must be a lane
#      (else no_such_lane), ride --resume-run (else needs_resume_run) and be a note — a readable file, UTF-8, not
#      blank, <= 8 KiB (else note_invalid); under the launch lock, before the gate, no live session (else
#      lane_running) and the run not `## Status: done` (else run_done). Each prints `lane-launch: NOTE_UNDELIVERED —
#      <lane> — <reason> — …` first and exits 5, no process. After the gate and the own-run checks, right before the
#      spawn, the note is written into <lane>/.supervisor/inbox/owner-notes/ and run through `meta-sync.sh scrub`
#      (a hit or a scrub that cannot run ⇒ taken back, note_invalid, exit 5). A launch that then refuses or starts
#      nothing takes the note back and adds `… — not_launched — …` (its own exit code kept); a started one prints
#      `lane-launch: NOTE_QUEUED — <lane> — <id> — …`.
#   4. Spawn: `claude -p` with the lane allowlist / disallow list below, `--plugin-dir` pinned to the
#      coordinator's plugin root (LOOMWRIGHT_ROOT), `--append-system-prompt` = the fixed headless-lane text, env
#      CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0 with CLAUDE_PID / CLAUDECODE / LOOMWRIGHT_HOLDER_PID unset. Prompt:
#      `/loomwright:automate --backlog .supervisor/lane-backlog.md` (repo-relative; the session runs in the lane dir) or
#      `/loomwright:automate --resume <run_id>` (the lane's own run id only — never a bare --resume).
#
# Liveness: ONE helper, `lanes_proc_alive <pid> <pid_start> <lane_dir>` — the pid is alive, its
# `ps -o lstart=` equals the recorded start time, and `ps -ww -o command=` shows this script's
# `_lane-run <lane_dir>` wrapper. A recycled pid is never alive. lane-remove and pick-guard use it.
#
# Inbox protocol: relay-hook records the question (`asked_at` UTC) and returns `defer`; the lane exits
# `stop_reason: tool_deferred`. lane-answer accepts exactly the question's own option labels
# (multiSelect: comma-joined, each validated; one unknown label refuses the whole answer); a note alone
# is refused. The note IS delivered: on resume relay-hook returns `allow` with `updatedInput.answers`
# and `updatedInput.annotations` = {<question>: {notes: <note>}} for every answered question.
# A PermissionRequest[AskUserQuestion] (a question bundled with other calls) is denied with a re-ask.
# Superseded questions: when relay-hook records a NEW question id, every older question of the lane with
# no answer file was abandoned (a deferred question ends the process, so a new id means the session moved
# on) and moves to questions/superseded/ with one lane `## Progress` line (_lanes_supersede_older).
# Pending = _lanes_pending_questions, the one reader; lane-answer refuses a superseded id by name.
# Policy answers (parallel-automate/21 B6): before deferring, relay-hook asks `lane-policy.sh decide`
# (an EXACT catalog lookup, never a model judgement) against lane.json's carried `policy`. Only a full
# answer — every question of the call a catalogued `allowed` gate with a policy label — is applied: it
# is validated by _lanes_validate_answers like an owner answer, recorded as the answer file above, one
# `policy answer: <code> → <label> (policy_sha <12>)` lane `## Progress` line is appended (fail-SAFE),
# and the hook returns the answered branch's `allow` + `updatedInput` (no defer, no resume). `policy`
# null, `human`, or any error ⇒ exactly today's question file + defer.
#
# Failure posture: correctness gates (lane-remove refusals, pick-guard, init-check, launch authority,
# origin-before-fetch, remote branch-name hit, validation-gate — anything unreadable reads `unrun`) fail
# CLOSED; relay-hook outside a lane emits `{}`. With LOOMWRIGHT_PHASE_DIR set (a phase session's hook,
# phase.sh) relay-hook records under that phase dir instead — never the lane inbox — and a value naming no
# valid phase dir emits `{}`.
# Every meta-sync call passes `--branch` explicitly (the mode line's branch).
#
# Observation (lane-status, lane-feed, lane-readiness) fails SAFE: an absent or unreadable source reads
# `unknown` and the command exits 0 — EXCEPT `lane-status --leaks --snapshot`, which exits 1 naming why
# when it wrote no snapshot. With no lane table yet (§14 step 5 precedes step 6), `--leaks` derives the
# parent run id and the primary from <parent_runfile>. lane-status state, first match wins:
# removed/abandoned, answer_pending, blocked_launch, held_for_load (awaiting_input instead while the
# lane holds an unanswered question and no process runs), created, missing, running
# (lanes_proc_alive), awaiting_input, the run
# file's park (merged / gone after reconcile-item; `scope_hold` — an N > 1 lane held before its Supervisor phase; `no_pr_stop` — a deliberate stop with no PR, never resumed), lost_to_reset (boot later than the last launch),
# died (.died marker), running again while an answered deferred question's resume is not yet visible
# (answer written ≤ LOOMWRIGHT_LANES_RESUME_GRACE_S ago, default 120), stalled (process gone, not parked,
# no question; its reason names the resume: `--continue`, or `--resume-run` when its driver stopped the pass or its
# last --continue left the driver's pending step unrun, `L<n>.continued`). Keep-awake is SUGGESTED on macOS
# (`caffeinate -i -w <coordinator pid>`); only `lane-status --keep-awake` starts it.
#
# Test seams: LOOMWRIGHT_LANES_META_SYNC (meta-sync.sh path), LOOMWRIGHT_LANES_SETUP_MEMORY
# (setup-memory.sh path), LOOMWRIGHT_LANES_HELPERS (automate-helpers.sh path),
# LOOMWRIGHT_LANES_INIT_WAIT_S (default 15: wait for the session id), LOOMWRIGHT_LANES_STOP_GRACE_S
# (default 60: TERM→KILL grace for --stop, per process: the driver, then each phase), LOOMWRIGHT_MACHINE_LOAD_CMD, LOOMWRIGHT_LANE_RECHECK_S,
# LOOMWRIGHT_GH_BIN, LOOMWRIGHT_LANES_CI_SLOT, LOOMWRIGHT_LANES_PGREP, LOOMWRIGHT_LANES_PS (the --leaks
# claude-p process table), LOOMWRIGHT_LANES_LSOF / LOOMWRIGHT_LANES_PROC (its working-directory readers),
# LOOMWRIGHT_LANES_CAFFEINATE,
# LOOMWRIGHT_LANES_UNAME, LOOMWRIGHT_LANES_COORDINATOR_PID, LOOMWRIGHT_LANES_BOOT_EPOCH,
# LOOMWRIGHT_LANES_TOKEN_LEDGER, LOOMWRIGHT_LANES_WATCH_ITERATIONS, LOOMWRIGHT_LANES_WATCH_INTERVAL_S,
# LOOMWRIGHT_LANES_LOCK_WAIT_S (default 30: the bound on waiting for a live lock holder),
# LOOMWRIGHT_LANES_RESUME_GRACE_S (default 120: the answer-relaunch gap read as running, not stalled),
# LOOMWRIGHT_LANES_TRAIL (default: the helpers path — whose `trail-pr` runs the lane's gated push),
# LOOMWRIGHT_LANES_NOTIFY_DESKTOP / LOOMWRIGHT_LANES_SEND_WEBHOOK (lane-park-notify's two notifiers),
# LOOMWRIGHT_LANES_LIVE_PR_TTL_S (default 60: how long lane-status waits before re-asking gh about a running lane's
# branch that had no PR), LOOMWRIGHT_LANES_POLICY (lane-policy.sh path), LOOMWRIGHT_LANES_RUN_LOCK (run-lock.sh path, fleet-closeout),
# LOOMWRIGHT_LANES_SCOPE_LAUNCH (the command lane-scope-decide relaunches through instead of `lane-launch`),
# LOOMWRIGHT_LANES_FILL_STATUS (a file holding the lane-status --json document lane-fill reads instead).
#
# Modules (sourced in this order from automate-lanes.d/):
# - common.sh: now_utc … _lanes_merge_hooks — shared helpers, the D6 lane-table lock (_lt_*), _lane_ctx,
#    lanes_proc_alive (the ONE liveness helper), salvage, the relay-hook merge (`_merge-hooks`)
# - create.sh: lanes_create (`lane-create`)
# - launch.sh: _lanes_regime_ok … _lanes_last_result — the launch contract: regime, admission, the
#    launch lock, gate opt-out carry, spawn, the `_lane-run` wrapper, lanes_launch (`lane-launch`)
# - notes.sh: _lanes_note_check, _lanes_note_prepare, _lanes_notes_mark, _lanes_notes_of / _lanes_notes_doc,
#    _lanes_notes_end / _lanes_notes_shut, lanes_note — owner notes: written and scrubbed, `lane-note` for a working
#    lane, each lane's `notes` in lane-status, and the ones a lane never read named when it ends.
# - relay.sh: _lanes_hook_root … _lanes_deliver_pending — lanes_relay_hook (`relay-hook`), policy answers,
#    answer validation, lanes_answer (`lane-answer`, `--deliver-pending`)
# - remove.sh: _lanes_stop_pid … lanes_convert_ready — lanes_remove (`lane-remove`, its refusals,
#    `--abandon`'s metadata push), _lanes_sg_remove (lane-scope-decide defer / drop: its refusals and lock),
#    lanes_convert_ready (`lane-convert-ready`)
# - notify-guards.sh: _lanes_click_action … lanes_branch_check — lanes_park_notify (`lane-park-notify`),
#    lanes_info (`lane-info`), lanes_init_check (`init-check`), lanes_pick_guard (`pick-guard`),
#    lanes_branch_check (`branch-check`)
# - status-read.sh: _lanes_dash … _lanes_tokens_record — the OBSERVATION readers lane-status builds on:
#    run-file fields, questions, inbox, keep-awake, the lane resolver, timeline, the status document and
#    its plain render, resources, tokens
# - park-leaks.sh: lanes_park … lanes_leaks — lanes_park (`lane-park`), lanes_drain_check
#    (`lane-drain-check`), the `lane-status --leaks` sections
# - status.sh: lanes_status … lanes_feed — lanes_status (`lane-status`, `--watch`, `--list`, the `--json`
#    forms and their shared row / peak / run-start readers), lanes_wait (`lane-wait`, _lanes_quick_state),
#    lanes_feed (`lane-feed`)
# - evidence.sh: _lanes_ev_set … _lanes_ev_step — the shared Validation reader's evidence-file lookup: the
#    gated item's declared `Verdict:` lines of the [<pkg>/]docs/evidence/*.md files a PR adds or changes (fail CLOSED)
# - readiness.sh: _lanes_rd_section … lanes_validation_gate — the shared Validation reader,
#    lanes_readiness (`lane-readiness`), lanes_validation_gate (`validation-gate`)
# - wave.sh: _lanes_base_of … lanes_wave_plan — WAVE CLOSE: lanes_fleet_closeout (`fleet-closeout`),
#    _lanes_wave_resolve (automate-wave.sh sources this file for it), lanes_wave_plan (`wave-plan`)
# - wave-mode.sh: _lanes_wave_mode … _lanes_sg_perpr_note — per-PR mode (`wave: off`): the recorded mode,
#    its one-time `## Run Config` record (from lane-create), lanes_base_check (`lane-base-check`, the merge queue),
#    lanes_catchup (`lane-catchup`, the catch-up check before a lane's READY park), and the scope re-gate
#    question's per-PR wording (_lanes_sg_perpr … _lanes_sg_perpr_note, read by scope.sh), and lanes_append_files
#    (`lane-append-files`, the owner's append_files a per-PR lane may share, read by supervisor-next-step.sh)
# - fill.sh: _lanes_fill_n … lanes_parallel_set — why a fill runs fewer lanes than N: lanes_fill (`lane-fill`) over the
#    planner's own `plan-waves --fill`, its ## Progress line and <run_id>.fill.json sidecar, the sidecar reader
#    lane-status --json shows as `fill` (_lanes_fill_json), the parent finalize's `fill summary:` line, and the
#    read-only --json fill-plan report (_lanes_fill_reason … _lanes_fill_report); the lane
#    count itself: lanes_parallel_resolve (`parallel-resolve`, the flag or the owner's profile default) and lanes_parallel_set
#    (`lane-parallel`, the owner's live change)
# - handmerge.sh: _lanes_hm_field … lanes_handmerge_decide — a lane whose PR the owner merged by hand: the
#    merged-head check, the AUT-MERGED hold, fleet-closeout's hand-merged step (_lanes_hm_gate),
#    lane-convert-ready's hand-merged phase, lanes_handmerge_decide (`lane-handmerge-decide`)
# - phase.sh: _lanes_phase_ctx … lanes_phase_answer — fresh session per phase: lanes_phase_check
#    (`phase-check`), lanes_phase_launch (`phase-launch`), lanes_phase_wait (`phase-wait`),
#    lanes_phase_answer (`phase-answer`); the phase dir, the relay-hook settings, the spawn env; the live
#    reading lane-status takes for a running lane (_lanes_live_phase, _lanes_live_pr, _lanes_live_json)
# - drift.sh: _lanes_rd_norm … lanes_req_carry — the ONE requirement-version reader: lanes_req_drift
#    (`lane-req-drift`), lanes_req_version (`lane-req-version`), lanes_req_carry (`lane-req-carry`), _lanes_rd_check (read by scope.sh and the driver)
# - scope.sh: lanes_scope_outside … _lanes_scope_inbox_rows — lanes_scope_outside (`scope-outside`): a brief's paths
#    outside its item's Touches; lanes_scope_diff (`scope-diff`): a local branch's changed files outside them (the
#    fence's _lanes_fence_outside); the scope re-gate: lanes_scope_check (`lane-scope-check`), lanes_scope_decide
#    (`lane-scope-decide`), _lanes_scope_held (read by `--inbox` and guard-lane-wait-armed.sh) — all through
#    readiness.sh's _lanes_declared / _lanes_brief_paths / _lanes_is_declared
# - overlap.sh: _lanes_ov_dir … _lanes_ov_scope_doc — merge overlap (D80): lanes_merge_overlap (`merge-overlap`),
#    lanes_merge_overlap_policy (`merge-overlap-policy`), lanes_merge_overlap_index (`merge-overlap-index`), lanes_merge_overlap_landed (`merge-overlap-landed`), the live-wave index (_lanes_ov_index_write from lane-create,
#    _lanes_ov_index_clear from fleet-closeout) and `lane-status --json --scope` (_lanes_ov_scope_doc)
# - ended.sh: _lanes_end_record … _LANES_END_JQ — why an ended lane ended: the `<lanes root>/<lane>.ended.json` record
#    (written by lane-scope-decide defer / drop and lane-remove) and lane-status --json's `end` (_lanes_end_doc)
# - stop-question.sh: _lanes_stop_held … _lanes_stop_answer — a lane that stopped with no PR: its AUT-NOPR question
#    (Defer / Drop) on `lane-status --inbox`, `lane-answer <lane> no_pr_stop`, and the stopped-lane reader
#    guard-lane-wait-armed.sh uses
# Every module is sourced by name at the position its code held when this was one file (the loader
# below); the header, the config block, die, _lanes_usage, lanes_main and the direct-run guard stay
# here. A "see the header in automate-lanes.sh" pointer to a function lands on its module above.
set -uo pipefail

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
HERE="$(dirname "$SELF")"
# The install root comes from the vendor-neutral resolver (docs/CORE_CONTRACT.md "Root resolution"),
# sourced in a SUBSHELL so this script adds nothing to the environment of the lanes it spawns.
# A missing resolver keeps the old location-derived fallback (this script's parent dir).
PLUGIN_ROOT="$( . "$HERE/resolve-loomwright-root.sh" 2>/dev/null && printf '%s' "$LOOMWRIGHT_ROOT" )" || PLUGIN_ROOT=""
[ -n "$PLUGIN_ROOT" ] || PLUGIN_ROOT="$(cd "$HERE/.." && pwd)"
META_SYNC="${LOOMWRIGHT_LANES_META_SYNC:-$HERE/meta-sync.sh}"
SETUP_MEMORY="${LOOMWRIGHT_LANES_SETUP_MEMORY:-$HERE/setup-memory.sh}"
HELPERS="${LOOMWRIGHT_LANES_HELPERS:-$HERE/automate-helpers.sh}"
TRAIL="${LOOMWRIGHT_LANES_TRAIL:-$HELPERS}"   # whose `trail-pr` runs the lane's evidence-gated push (F11)
POLICY="${LOOMWRIGHT_LANES_POLICY:-$HERE/lane-policy.sh}"      # resolve (lane-create) / decide (relay-hook)
RUN_LOCK="${LOOMWRIGHT_LANES_RUN_LOCK:-$HERE/run-lock.sh}"     # fleet-closeout's wave-lock release

# The lane allowlist (the minimum S1 found sufficient) and the DISALLOW list. These two are the only
# lines in this file that may name the merge / admin tokens (Validation 3 greps for them). The list
# also denies the GitHub merge endpoints reachable through `gh api` (the REST pulls/<n>/merge PUT and
# the GraphQL merge / auto-merge mutations); `gh api graphql` itself stays allowed because a lane's
# own drain reads review threads through it. Honest limit: a deny list is a TRIPWIRE, not a sandbox —
# any other route to the merge API (e.g. a raw HTTP client carrying a token) is not covered. The
# merge invariant's real backstop is that a lane only ever parks (`ready_for_release` in a wave lane,
# `awaiting_merge` in a single or per-PR lane — `lane-park`) and reaches a merge only through the
# automate-loop §10 trusted gate (`gate-eval`), and only with `auto_merge: true` in its lane.json — a wave
# lane never gets it (`--auto-merge` with N > 1 under wave mode is refused at INIT).
LANE_ALLOWED_TOOLS="Bash,Read,Edit,Write,Glob,Grep,Task,Agent,AskUserQuestion"
LANE_DISALLOWED_FIXED="Bash(gh pr merge:*),Bash(gh pr merge *),Bash(*--admin*),Bash(gh api *pulls/*/merge*),Bash(gh api *mergePullRequest*),Bash(gh api *enablePullRequestAutoMerge*),Bash(git push --force:*),Bash(git push -f:*),Bash(git push --force-with-lease:*),Bash(git push *--force*)"
# LANE_SYS — the fixed headless-lane text. What it says about background work is what L8 of run
# automate-2026-10-15-163325 showed (2026-10-16, its stream log): a foreground `until` loop polling a finished
# subagent's transcript passed its 600s Bash timeout and was MOVED to the background (not stopped); its condition
# (the transcript's last line an assistant message) never came true, because the last line was an `attachment`.
# The lane then asked the owner and its turn ended `tool_deferred`, but under the lane's no-ceiling background wait
# (step 4 "Spawn" above) the process waited on that task instead of exiting. When the coordinator killed the loop, its completion
# started a NEW turn that ended plain, so the question park was lost and the question orphaned.
LANE_SYS="You are running as a HEADLESS lane (claude -p). When your turn ends, this process does not exit until every background task has finished, and a finished background task starts another turn. Never end your turn to wait for background work (CI, checks, subagents, long commands): wait in the FOREGROUND with a blocking Bash call or a Monitor you wait on. A Bash call that outlives its timeout is moved to the background, not stopped, so every wait loop needs its own deadline, shorter than the call's timeout. Never poll a subagent's transcript or output files to tell whether it finished (their format is internal): wait for the subagent's own result. Before you ask the owner, stop every background task still running: one left running keeps this process alive, and its completion ends the question park. End your turn only when the item is parked, or when you must ask the owner via AskUserQuestion."
LANE_CONTINUE_MSG="continue where you left off; wait in the foreground"
LT_HEADER="$(printf '#lane\tpath\titem\trun_id\tpid\tpid_start\tsession_id\tstate\tlast_launch_utc\tblocked_reason')"

die() { echo "automate-lanes: $*" >&2; exit 1; }
# >>> module loader (_lanes_source / _lanes_bundle) — entry-point only, belongs to no module
# The lane code lives in automate-lanes.d/<name>.sh (automate-speed/19, move-only). Each module is
# sourced by ONE `_lanes_source <name> || …` line between `# >>> automate-lanes.d/<name>.sh` and
# `# <<< automate-lanes.d/<name>.sh` markers, at the position its text held when this was a single
# file, so `_lanes_bundle` (this script with each such line replaced by the module's text) reproduces
# that file's line order. Listed by name, never globbed: a stray file in automate-lanes.d/ is never
# sourced. The directory is resolved from THIS file's `${BASH_SOURCE[0]}`, never `$0` — automate-wave.sh
# and guard-lane-wait-armed.sh source this file, and `$0` is then the caller. `SELF` stays this entry
# point, so every `bash "$SELF" …` re-invocation and _lanes_usage's header read are unchanged.
# A missing or unreadable module fails CLOSED with `automate-lanes: missing module file:
# automate-lanes.d/<name>.sh` on stderr: run directly ⇒ exit 1; SOURCED ⇒ the source itself returns 1
# (never an exit), so a sourcing caller's own fallback runs.
_lanes_source() {
  local _lanes_f
  # No `dirname`: this runs once per file on every start, and each call would start two processes.
  case "${BASH_SOURCE[0]}" in */*) _lanes_f="${BASH_SOURCE[0]%/*}" ;; *) _lanes_f=. ;; esac
  _lanes_f="$_lanes_f/automate-lanes.d/$1.sh"
  { [ -f "$_lanes_f" ] && [ -r "$_lanes_f" ]; } \
    || { echo "automate-lanes: missing module file: automate-lanes.d/$1.sh" >&2; return 1; }
  . "$_lanes_f"
}
# _lanes_bundle [<entry>] — print <entry> (default: this script) with every `_lanes_source <name> || …`
# line replaced by automate-lanes.d/<name>.sh read from beside it: ONE self-contained file (a test
# evals this one function and builds its mutants from the output). A missing, unreadable or empty
# module prints one stderr line naming it and returns 1.
_lanes_bundle() {
  local _lanes_e="${1:-$SELF}"
  LANES_MOD_DIR="$(dirname "$_lanes_e")/automate-lanes.d" awk '
    /^_lanes_source [a-z][a-z-]* \|\| \{ return 1 2>\/dev\/null \|\| exit 1; \}$/ {
      f = ENVIRON["LANES_MOD_DIR"] "/" $2 ".sh"; n = 0
      while ((r = (getline l < f)) > 0) { print l; n++ }
      close(f)
      if (r < 0 || n == 0) { print "automate-lanes: missing module file: automate-lanes.d/" $2 ".sh" > "/dev/stderr"; exit 1 }
      next
    }
    { print }
  ' "$_lanes_e"
}
# <<< module loader
# >>> automate-lanes.d/common.sh
_lanes_source common || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/common.sh
# >>> automate-lanes.d/create.sh
_lanes_source create || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/create.sh
# >>> automate-lanes.d/launch.sh
_lanes_source launch || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/launch.sh
# >>> automate-lanes.d/notes.sh
_lanes_source notes || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/notes.sh
# >>> automate-lanes.d/relay.sh
_lanes_source relay || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/relay.sh
# >>> automate-lanes.d/remove.sh
_lanes_source remove || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/remove.sh
# >>> automate-lanes.d/notify-guards.sh
_lanes_source notify-guards || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/notify-guards.sh
# >>> automate-lanes.d/status-read.sh
_lanes_source status-read || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/status-read.sh
# >>> automate-lanes.d/park-leaks.sh
_lanes_source park-leaks || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/park-leaks.sh
# >>> automate-lanes.d/status.sh
_lanes_source status || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/status.sh
# >>> automate-lanes.d/evidence.sh
_lanes_source evidence || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/evidence.sh
# >>> automate-lanes.d/readiness.sh
_lanes_source readiness || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/readiness.sh
# >>> automate-lanes.d/wave.sh
_lanes_source wave || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/wave.sh
# >>> automate-lanes.d/wave-mode.sh
_lanes_source wave-mode || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/wave-mode.sh
# >>> automate-lanes.d/fill.sh
_lanes_source fill || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/fill.sh
# >>> automate-lanes.d/handmerge.sh
_lanes_source handmerge || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/handmerge.sh
# >>> automate-lanes.d/phase.sh
_lanes_source phase || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/phase.sh
# >>> automate-lanes.d/drift.sh
_lanes_source drift || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/drift.sh
# >>> automate-lanes.d/scope.sh
_lanes_source scope || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/scope.sh
# >>> automate-lanes.d/overlap.sh
_lanes_source overlap || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/overlap.sh
# >>> automate-lanes.d/ended.sh
_lanes_source ended || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/ended.sh
# >>> automate-lanes.d/stop-question.sh
_lanes_source stop-question || { return 1 2>/dev/null || exit 1; }
# <<< automate-lanes.d/stop-question.sh
_lanes_usage() { awk '/^# Usage \(standalone/ { on = 1 } on && /^#$/ { exit } on' "$SELF"; }

lanes_main() {
  local sub="${1:-}"; shift 2>/dev/null || true
  case "$sub" in
    lane-create) lanes_create "$@" ;;
    lane-launch) lanes_launch "$@" ;;
    lane-note) lanes_note "$@" ;;
    relay-hook) lanes_relay_hook "$@" ;;
    lane-answer) lanes_answer "$@" ;;
    lane-remove) lanes_remove "$@" ;;
    lane-convert-ready) lanes_convert_ready "$@" ;;
    lane-info) lanes_info "$@" ;;
    lane-park) lanes_park "$@" ;;
    lane-drain-check) lanes_drain_check "$@" ;;
    init-check) lanes_init_check "$@" ;;
    pick-guard) lanes_pick_guard "$@" ;;
    branch-check) lanes_branch_check "$@" ;;
    lane-status) lanes_status "$@" ;;
    lane-feed) lanes_feed "$@" ;;
    lane-readiness) lanes_readiness "$@" ;;
    validation-gate) lanes_validation_gate "$@" ;;
    validation-runnable) lanes_validation_runnable "$@" ;;
    lane-park-notify) lanes_park_notify "$@" ;;
    lane-wait) lanes_wait "$@" ;;
    fleet-closeout) lanes_fleet_closeout "$@" ;;
    lane-base-check) lanes_base_check "$@" ;;
    lane-fill) lanes_fill "$@" ;;
    lane-parallel) lanes_parallel_set "$@" ;;
    parallel-resolve) lanes_parallel_resolve "$@" ;;
    lane-catchup) lanes_catchup "$@" ;;
    lane-handmerge-decide) lanes_handmerge_decide "$@" ;;
    wave-plan) lanes_wave_plan "$@" ;;
    run-owner-note) lanes_run_owner_note "$@" ;;
    run-owner-rulings) lanes_run_owner_rulings "$@" ;;
    phase-check) lanes_phase_check "$@" ;;
    phase-launch) lanes_phase_launch "$@" ;;
    phase-wait) lanes_phase_wait "$@" ;;
    phase-answer) lanes_phase_answer "$@" ;;
    scope-outside) lanes_scope_outside "$@" ;;
    scope-diff) lanes_scope_diff "$@" ;;
    lane-scope-check) lanes_scope_check "$@" ;;
    lane-append-files) lanes_append_files "$@" ;;
    lane-scope-decide) lanes_scope_decide "$@" ;;
    lane-req-drift) lanes_req_drift "$@" ;;
    lane-req-version) lanes_req_version "$@" ;;
    lane-req-carry) lanes_req_carry "$@" ;;
    merge-overlap) lanes_merge_overlap "$@" ;;
    merge-overlap-policy) lanes_merge_overlap_policy "$@" ;;
    merge-overlap-index) lanes_merge_overlap_index "$@" ;;
    merge-overlap-landed) lanes_merge_overlap_landed "$@" ;;
    _lane-run) lanes_run_wrapper "$@" ;;
    _merge-hooks) _lanes_merge_hooks "$@" ;;
    -h|--help|help) _lanes_usage ;;
    *) _lanes_usage >&2; return 2 ;;
  esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then lanes_main "$@"; exit $?; fi
