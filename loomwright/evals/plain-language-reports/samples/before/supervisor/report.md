PR #1166 (https://github.com/vikashruhilgit/loomwright/pull/1166) is open against `main` with required CI green. The Supervisor run finished as `completed` and its review ended in PASS. The SUPERVISOR_RESULT block is written to `.supervisor/automate/automate-2026-12-09-005520-L8.supervisor-result.md`.

**What the PR does:** `build-capabilities.sh` now holds one rule table, `HOST_LIMIT_RULE`, and one evaluator, `host_limit_of`. Every `commands[]` entry publishes `host_limit` and `host_limits` from that rule:

| Command | `host_limit` | `host_limits` |
|---|---|---|
| `/automate` | `never_from_host` | `--auto-merge`, `--merge-parked` |
| `/janitor` | `manual_only` | none |
| `/autonomous`, `/supervisor` | `null` | none |

Two new read-only probes, `--host-limit <tokens>` and `--host-limit-rule`, evaluate or print the rule without generating anything. The contract doc and `capabilities.json` are updated, and there is a changelog fragment but no version bump.

**What review found:** the first review failed, and two fix rounds followed (commits `adcae036` and `ae5242e1`). They closed:
- Two HIGH bypasses of the rule's main promise. A shell operator or redirect could take the place of `run-lock.sh`'s safe first argument (`run-lock.sh >status release --force-unlock` read as `null`). Backslash escapes slipped through too (`--auto\-merge` read as `null`).
- A red required check: two new `| grep -q` pipes in the test failed the pipefail gate.
- `janitor-report.sh act --force-unlock` reached a lock break but read `null`. That script is now limited to `manual_only`, which matches the published `janitor-act` action.
- The contract overclaimed what the rule reads. It now says the rule reads literal tokens only and names the routes it cannot see: globs, `$VAR`, skills such as `/automate-loop`, and sourced script functions.
- The rule table's format checks had no tests; each now has one.

The final review passed with three LOW findings left unfixed, below the MEDIUM fix floor.

**Things to know:**
- **No automatic drain was started.** The lane's `/automate` run sets `auto_review: false` because it owns the one review drain for this PR itself.
- **The dismissed-findings comment never reached the PR.** GitHub GraphQL failed twice and the REST call also failed. The three dismissed findings are logged in `state.md` and listed in the result file.
- **The publish guard blocked my first push.** It could not work out which directory a command containing a heredoc PR body was publishing from, so it denied it. A plain `git push` passed once the body was in a file. The guard was right to refuse an unreadable command; nothing was bypassed.
- **The pin-mutation runner could not apply any of the brief's 18 rows** because they are written in prose. The reviewers applied them by hand, and each made the test fail as intended.
- **Already broken before this PR:** macOS `/bin/bash` 3.2 cannot parse a block of `build-capabilities.sh`. This reproduces at base `74679da7`; CI's bash 5 is unaffected.
- **Not verified:** how Loomwright Studio actually consumes the new fields. There is no Studio runtime here.

The run lock is released, the job brief is in `jobs/done/`, and the lane checkout is back on `main`. The PR is not merged; that is yours to do.
