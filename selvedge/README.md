# selvedge

Selvedge checks finished work against its brief and reports an **evidenced PASS/FAIL per
acceptance criterion**. It is a sibling plugin in the `atelier` marketplace, next to Loomwright,
and it **releases on its own**: its own version, changelog and CI gate.

What ships today:

- **Target safety** — a committed `selvedge.json` with an exact-origin allowlist, the `selvedge env`
  commands (`check`, `init`, `approve`, `hook`), and the browser guard: a runner-owned proxy plus a
  `context.route` layer that refuse every connection to an origin you did not list.
- **Criteria to a frozen plan** — `selvedge criteria` turns acceptance criteria into
  `criteria.json` and flags vague ones; `selvedge snapshot` shows a planner an allowed page's
  accessibility tree; `selvedge plan` has a planner write typed steps, lints them statically, and
  freezes the plan with its sha256 in a run folder before anything runs.
- **A verdict no model wrote** — `selvedge run` executes the frozen plan's typed steps in the
  guarded browser with no model call and writes every evidence line itself; `selvedge verdict`
  derives PASS / FAIL / BLOCKED / NOT_VERIFIABLE per criterion from those lines and the plan only.
  `run --replay` re-runs a frozen plan unchanged for regression; `run --trace` keeps a redacted
  Playwright trace.
- **The verdict where it is read** — `selvedge comment` puts a run's verdicts on the PR as one
  text-only comment, updated in place; `/selvedge:verify` runs the whole check from Claude Code in a
  separate verifier subagent that has only Bash and Read, and `skills/verify/SKILL.md` gives any
  other agent host the same workflow.
- **Setup that asks only what it cannot find** — `/selvedge:setup` has a separate Bash+Read scout
  scan the repo and look at the running app read-only, proposes `selvedge.json` with the evidence
  for each setting, asks only what it could not find and writes only after a yes; run again later,
  it proposes only what changed.

## Quick start

From nothing to a first verdict on the bundled sample app; the target is 15 minutes or less, most
of it reading and the browser download. You need Node.js >= 18, git, and Claude Code signed in with your Claude
login; no other account or key. Each block is one step: copy it, run it, and compare the line after
it. The measured runs are in [`docs/quick-start-timing.md`](docs/quick-start-timing.md).

**1. Install the plugin.** In a Claude Code session (these are session commands, not shell
commands; skip the first one if you already added the `atelier` marketplace):

```
/plugin marketplace add vikashruhilgit/loomwright
```

```
/plugin install selvedge@atelier
```

Expected: Claude Code says `selvedge` is installed. Restart the session if it asks you to.

**2. Put the CLI on your `PATH`** with `selvedge install-cli`. This is required (why:
[Install](#install)). Before the CLI is on `PATH`, run the installed copy's own `install-cli` in a
terminal (a fresh install has exactly one version folder):

```
~/.claude/plugins/cache/atelier/selvedge/*/bin/selvedge install-cli
```

Expected: `selvedge: linked /Users/<you>/.local/bin/selvedge -> …/bin/selvedge`, then a note to
re-run it after each plugin update. If it also prints `… is not on your PATH`, add that folder for
this shell (and to your shell profile, e.g. `~/.zshrc`), then check:

```
export PATH="$HOME/.local/bin:$PATH"
```

```
selvedge --version
```

Expected: `selvedge <version>`.

**3. Make a demo folder** with its own Playwright (Selvedge ships none; it uses the project's):

```
mkdir selvedge-demo && cd selvedge-demo
```

```
git init
```

```
npm init -y
```

```
npm i -D playwright
```

Expected: `Initialized empty Git repository in …/selvedge-demo/.git/`, then a `package.json`, then
`added 2 packages` (the count can differ).

**4. Download Chromium for that Playwright** (about 300 MB: Chromium, its headless shell and
FFmpeg; the slowest command):

```
npx playwright install chromium
```

Expected: three progress bars, each ending in a line such as `Chrome for Testing … downloaded to
…/ms-playwright/chromium-…`, and no error.

**5. Write `selvedge.json`** for the sample app's port:

```
selvedge env init --port 4173
```

On a terminal it first asks `Is this app's data disposable (safe for checks to change)? [y/N]`;
press Enter: the sample app's three criteria below only read, so the default `"read_only": true`
(only GET, HEAD and OPTIONS reach the app) is right. Expected:

```
selvedge env: added .selvedge/ to …/selvedge-demo/.gitignore
selvedge env: wrote …/selvedge-demo/selvedge.json (origin http://localhost:4173, port from --port)
selvedge env: read_only: on (only GET, HEAD and OPTIONS reach the app; seed and reset never run)
```

**6. Check everything with `selvedge doctor`:**

```
selvedge doctor
```

Expected: one `ok` line per check, exit 0:

```
ok Node >= 18 (<version>)
ok Playwright library (<version>, from this repo)
ok Chromium browser (<path>)
ok selvedge.json (http://localhost:4173)
ok hook approvals (no hooks)
ok read-only (on: only GET, HEAD and OPTIONS reach the app)
ok planner (claude at <path>)
```

Any `FAIL <check>: <fix>` line names its own fix: run that, then `selvedge doctor` again. With no
Node at all it prints the Node `FAIL` line and `skipped: the other checks need Node`.

**7. Start the sample app in a second terminal** (it runs until you press Ctrl-C):

```
selvedge sample-app --port 4173
```

Expected:

```
selvedge sample app: serving on http://localhost:4173 (Ctrl-C to stop)
pages: http://localhost:4173/cart, http://localhost:4173/echo, http://localhost:4173/slow
in your demo repo: selvedge env init --port 4173
```

`sample-app` serves the app Selvedge's own tests use (`tests/fixtures/app-server.mjs`; its header
lists every page) on port 4173 unless you pass `--port N`, with no time limit (the tests' own
`serve` mode has a 15-minute watchdog; `sample-app` has none). Before it listens it connects to the
port on 127.0.0.1 and on ::1 (`localhost` can resolve to either), so a port another server already
answers on, whether bound to 127.0.0.1, to ::1 or to every address, exits 1 and names the port.
Pick another with `--port <N>`; step 5 has already written `selvedge.json` (and `env init` will not
overwrite it), so change the origin in its `origins` list to `http://localhost:<N>`, or move the
file aside and re-run `selvedge env init --port <N>`; and use `<N>` in place of 4173 in every URL in
steps 8 and 9 and the terminal check below (an origin `selvedge.json` does not list is BLOCKED).

**8. Verify three criteria.** Back in the demo folder, start Claude Code (`claude`) and send this
one message (the three criteria are plain text, one per line):

```
/selvedge:verify
- On http://localhost:4173/cart, after clicking "Open cart", the Total reads 6
- On http://localhost:4173/echo, after typing Ada in the User field, the page shows "Hello, Ada"
- On http://localhost:4173/slow, after clicking "Load price", the price reads 42
```

A verifier subagent plans the checks, freezes the plan and runs it in the guarded browser; this
takes a minute or more, mostly the planner. Approve its `selvedge` commands when Claude Code asks.

**9. Read the verdict table.** The command shows one row per criterion, then the overall verdict,
the plan sha256 and the run folder (`.selvedge/runs/<run-id>/`), for example:

```
| Verdict | Reason | Criterion |
|---|---|---|
| PASS | | On http://localhost:4173/cart, after clicking "Open cart", the Total reads 6 |
| PASS | | On http://localhost:4173/echo, after typing Ada in the User field, the page shows "Hello, Ada" |
| PASS | | On http://localhost:4173/slow, after clicking "Load price", the price reads 42 |
Overall: PASS
```

The table's layout is Claude's; the verdicts are `verdict.json`'s, which no model wrote. To try a
FAIL, change `6` to `7` in the first criterion and run step 8 again.

**Without Claude Code's slash command**, the same check from the terminal (the planner still uses
the `claude` CLI, or `SELVEDGE_PLANNER`):

```
printf '%s\n' '- On http://localhost:4173/cart, after clicking "Open cart", the Total reads 6' '- On http://localhost:4173/echo, after typing Ada in the User field, the page shows "Hello, Ada"' '- On http://localhost:4173/slow, after clicking "Load price", the price reads 42' | selvedge criteria from-text > criteria.json
```

```
run_dir="$(selvedge plan criteria.json)" && selvedge run "$run_dir"
```

Expected: progress lines on stderr (`selvedge plan: …`, `selvedge run: …`), then one
`PASS <criterion id>` line per criterion and `verdict PASS <run dir>/verdict.json`.

Stop the sample app with Ctrl-C in its terminal when you are done.

## Honest limits

- **Web apps only.** Selvedge checks what a browser can see on the origins you list. Native,
  mobile and desktop targets come later.
- **BLOCKED** means the check could not run: something stopped it before it could decide (an
  unlisted origin, no Playwright, a step whose element was not there, no sign-in). It always names
  its reason.
- **NOT_VERIFIABLE** means the check ran but could not decide the criterion: the criterion is too
  vague to test, or nothing observable was read. It always names its reason too. Every BLOCKED and
  NOT_VERIFIABLE reason, with what it means, is in [BLOCKED and config reasons](#blocked-and-config-reasons).
- **Secrets.** An agent with shell access can read any file you can; Selvedge keeps secrets out of
  plans, evidence and comments but does not claim they are out of reach. The full statement is the
  [**Honest limit** under `auth` and the sign-in check](#auth-and-the-sign-in-check).
- **Accuracy is measured on a small set.** How often a verdict is right on the held-out
  known-answer set (false-PASS, false-FAIL and abstention, each with its 95% interval, and the
  Phase 3 gate verdict) is in [Measuring Selvedge](#measuring-selvedge-the-known-answer-set),
  generated from `eval/results.json`. Read the intervals, not only the point estimates, and for any
  one verdict read the evidence in its run folder.

## Install

```
/plugin install selvedge@atelier
```

Then put the CLI on your `PATH`:

```
selvedge install-cli        # or, before it is on PATH: <plugin dir>/bin/selvedge install-cli
```

`install-cli` links `$HOME/.local/bin/selvedge` to the plugin's `bin/selvedge`. It is **required**
for now, not optional: a plugin's `bin/` is measured on `PATH` when the plugin is loaded with
`--plugin-dir` (the desktop app's mechanism), but the installed-plugin CLI case is not yet
measured. Evidence and the owner-runnable check: [`docs/cli-discovery.md`](docs/cli-discovery.md).

`install-cli` prints what it did, is safe to re-run, and refuses to replace a regular file at
`$HOME/.local/bin/selvedge` (move that file aside first). If `$HOME/.local/bin` is not on your
`PATH`, it says so.

**Re-run `selvedge install-cli` after every `/plugin update`.** The link points at the installed
copy's real path, which sits in a per-release folder of the plugin cache. An update installs a new
folder, so until you re-run it the link keeps running the old CLI (`selvedge --version` shows the
old version), and it breaks once the old folder is cleaned up. `install-cli` prints this reminder
each time it runs.

## CLI

```
selvedge                 # version and the command list
selvedge --version       # selvedge <version>, read from .claude-plugin/plugin.json at run time
selvedge install-cli     # link the CLI into $HOME/.local/bin (re-run after each plugin update)
selvedge env <command>   # selvedge.json and its env hooks (below); needs Node.js >= 18
selvedge auth setup [--headed]         # sign in once; the session is kept outside the repo for run
selvedge criteria <command>   # acceptance criteria to criteria.json, and the testability pre-check
selvedge snapshot <url> [--steps <prefix.json>] --run-dir <dir>   # an allowed page's accessibility tree
selvedge plan <criteria.json>          # planner, lint and freeze into .selvedge/runs/<run-id>/
selvedge plan --init | --validate | --freeze …   # the same steps one at a time
selvedge run [--base <ref>] [--trace] [--non-interactive] <run-dir>   # execute a frozen plan, no model: evidence and verdict
selvedge run --replay <run-dir> [--base <ref>] [--trace] [--non-interactive]   # the same frozen plan again, in a new run folder
selvedge verdict <run-dir>             # per-criterion verdicts from evidence.jsonl + plan.json
selvedge comment <run-dir> --pr <n> [--yes]   # the verdicts on the PR as ONE text-only comment, updated in place
selvedge setup <scan|snapshot|answer|propose|apply> …   # find selvedge.json's settings, ask only what was not found, write after a yes
selvedge doctor          # check Node, Playwright and Chromium, selvedge.json, approvals, the planner: one fix per FAIL
selvedge sample-app [--port N]         # serve the bundled sample app on localhost:N (default 4173) until Ctrl-C
```

`--version` and `install-cli` need only bash and standard userland tools (no `jq`, no Node); the
CLI resolves its own real path through symlinks, so it works when run through the `install-cli`
link. **The `env`, `auth`, `criteria`, `snapshot`, `plan`, `run`, `verdict`, `comment`, `setup`,
`doctor` and `sample-app` commands need Node.js >= 18 on `PATH`**; without it they exit 1 and say so
(`doctor` as its own Node `FAIL` line). `snapshot`, `setup snapshot`, `run` and
`auth setup --headed` also need Playwright (see [How Playwright is found](#how-playwright-is-found)),
the default planner needs the `claude` CLI, and `comment` (like `criteria from-pr`) needs `gh`.

Exit codes: `0` ok, `1` an operation failed, `2` a usage error or **BLOCKED**, `3`
**NOT_VERIFIABLE**. A BLOCKED outcome prints its own stdout line `BLOCKED <reason>`, a
NOT_VERIFIABLE one `NOT_VERIFIABLE <reason>`; a config or usage problem names its reason on stderr.
When several apply, the lowest non-zero code wins (1, then 2, then 3). Every reason is in the
[table below](#blocked-and-config-reasons).

## `selvedge.json`

A committed file at the repo root. It says which origins the checker's browser may reach, and the
shell hooks that set up the app under test:

```json
{
  "schema_version": 1,
  "origins": ["http://localhost:3000"],
  "allow_remote": false,
  "allow_remote_mutation": false,
  "read_only": true,
  "hooks": {
    "seed": "npm run db:seed",
    "reset": "npm run db:reset",
    "auth_setup": "node scripts/make-test-user.js"
  },
  "ready": { "url": "http://localhost:3000/health/ready", "status": 200, "timeout_s": 60 }
}
```

- `schema_version` — must be `1`.
- `origins` — each entry exactly `scheme://host[:port]`, `http` or `https`: no path, query,
  fragment, userinfo or trailing slash. Matching is by parsed exact value: scheme, host **and**
  port. `http://localhost:3000` does not admit `http://localhost:3001`, and
  `https://shop.example.com/?next=localhost` is `shop.example.com`, not localhost. No regex, suffix
  or substring match exists anywhere.
- `allow_remote` — an origin whose host is not `localhost`, `127.0.0.1` or `[::1]` is refused
  unless this is `true`.
- `allow_remote_mutation` — with it `false` (the default), a remote origin gets only the read
  methods GET, HEAD and OPTIONS; every other method (POST, PUT, PATCH, DELETE, PROPFIND, MKCOL, a
  custom verb) is refused. This is an allow-list: a method not named here is refused.
- `read_only` — optional, default `false`. With `true`, no request other than GET, HEAD or
  OPTIONS reaches the app: every method other than GET, HEAD and OPTIONS is refused on **every** listed origin, localhost
  included, whatever `allow_remote_mutation` says. On a plain-HTTP origin both guard layers refuse
  it, each on its own; on an https origin the route layer does (a CONNECT tunnel hides the method
  from the proxy). The criterion whose action (a click, a form submit, a `request` step) sent it
  ends BLOCKED `read_only_mutation_refused`, and stderr names the method and origin
  (`<id>: read_only_mutation_refused: POST http://localhost:<port> …`). The `seed` and `reset`
  hooks never run (`BLOCKED env_hooks_read_only`, even approved); `auth_setup` still may.
  `selvedge env init` writes `"read_only": true` unless you say the app's data is disposable.
  **Limit:** after a criterion's last step the runner waits for the network to go quiet (up to
  5 s) before it checks once more; a write the page starts after that wait is still refused by the
  guard, but it does not change that criterion's outcome. The guard filters by method only, so it
  does not cover a GET handler with side effects (including a GET carrying a method-override
  header) or the messages sent over a WebSocket (its GET upgrade is let through, so dev-server live
  reload keeps working).
- `ready` — optional; only `url`, `status` (default `200`, an integer 100–599) and `timeout_s`
  (default `60`, a number ≥ 1). `url` must be an http(s) URL on a listed origin. `selvedge run`
  polls it with GET, through the guard proxy, at most once every 5 s, after the hooks (a reset may
  restart the app) and before the sign-in check or any browser launch, and goes on once it answers
  `status`. If it never does within `timeout_s`, every criterion is BLOCKED `target_not_ready`,
  nothing launches, and stderr names the last status (or `no answer`) and the first 300 characters
  of the body, redacted as read values are (the defaults plus `comment.redact`). Redaction always
  runs on a whole value before any cut: the whole body before the 300-character cut, the whole
  error message of a poll nothing answered before its first line is taken. A body over 64 KiB (or
  one whose read failed part-way) is not read whole, so it is not shown at all (`(body over 64 KiB
  or not read whole, not shown)`), as with every 64 KiB-cut reply; its status still counts. So a
  value a redaction pattern matches in the whole body is never shown in part; text no pattern
  matches is shown as is. A refusal the
  guard proxy writes itself (`X-Selvedge-Blocked`) never counts as the answer, even when `status`
  is `403`. An https URL is checked with certificate verification always on (an inherited
  `NODE_TLS_REJECT_UNAUTHORIZED=0` does not turn it off). With no `ready` key there is no poll.
- `hooks` — optional; only `seed`, `reset` and `auth_setup`. They run only after you approve them
  (below).
- `auth` — optional; only `env` and `signed_in_check`. `env` lists the names (never the values) of
  the environment variables `auth_setup` reads its credentials from, each `[A-Z_][A-Z0-9_]*`.
  `signed_in_check` is `{"url": …, "locator": …}`: a page on a listed origin and exactly one
  plan-step locator form (`role`, `label`, `text` or `testid`; never CSS or XPath) that matches
  only when signed in. `selvedge auth setup` keeps the session outside the repo
  ([`auth` and the sign-in check](#auth-and-the-sign-in-check)).
- `comment` — optional; only `read_values` (default `false`) and `redact` (default `[]`, a list of
  JavaScript regular expressions). With `"read_values": true` a PR comment shows the value each
  criterion read, after redaction; `redact` adds patterns to the default ones. `selvedge comment`
  reads this key from the PR's base branch only, never the working tree
  ([`comment`](#comment-the-verdict-on-the-pr)).

No other key is accepted. The JSON Schema is
[`schemas/selvedge-config.schema.json`](schemas/selvedge-config.schema.json).

## `env` commands

```
selvedge env check [--base <ref>]     validate selvedge.json; report the hook approval state
selvedge env init [--port <N>] [--data-disposable]
                                      write a local-only selvedge.json; never overwrites one
selvedge env approve [--base <ref>]   show every hook and its sha256; record your approval (TTY only)
selvedge env hook <name> [--base <ref>]
                                      run one approved hook (seed, reset, auth_setup) at the repo root
```

- **`check`** prints where the config came from, the origins (each marked local or remote), the
  hooks with their sha256, the approval state (`approved`, `unapproved` or `no hooks`), and a scope
  line: the guard covers the browser only.
- **`--base <ref>`** reads the committed `<ref>:selvedge.json` (`git show`) and never the working
  tree, so a pull request cannot widen its own allowlist or change its hooks' command text. It
  does not pin the files a hook runs: see the limit under "Where approvals live". Without it the
  working-tree file is read and the output says `config source: working tree (no --base)`. An
  unreadable `<ref>:selvedge.json` is `base_config_unreadable`, never a fallback to the working tree.
- **`init`** writes `schema_version: 1`, exactly one origin `http://localhost:<port>`, both
  `allow_*` keys `false`, no hooks and `"read_only": true` — unless the app's data is disposable:
  on a TTY it asks `Is this app's data disposable (safe for checks to change)? [y/N]` (only `y` or
  `yes` counts), and `--data-disposable` says so without asking; either one leaves the key out.
  With no TTY and no flag it writes `"read_only": true`. It then tries `/health`, `/healthz`,
  `/ready`, `/health/ready` and `/api/health` on that port (one GET each, through the guard proxy)
  and, on a TTY, offers the first that answers 2xx (`Use <url> as the ready check? [Y/n]`); yes
  writes `"ready": {"url": …, "status": <its status>, "timeout_s": 60}`. Without a TTY it writes
  no `ready` and prints the URL it found as a `note:`. The port comes from `--port`, else from a `--port N`, `-p N`
  or `PORT=N` in `package.json`'s `scripts.dev` / `scripts.start`, else from a prompt on a TTY; with
  none of those it exits 2 `port_required`. It never writes a non-local origin. First of all,
  before it looks for `selvedge.json` or a port, it appends the line `.selvedge/` to the repo's
  `.gitignore` (creating the file), unless a line there already ignores `.selvedge` — so the run
  folders and `runs.jsonl` are never committed, even when `selvedge.json` already exists or init
  then fails. The line never changes init's exit code.
- **`approve`** needs an interactive terminal (`approve_requires_tty` otherwise, nothing written).
  It prints every hook and the sha256 of the canonical `hooks` object (sorted keys, no whitespace)
  and records it only on an explicit `y`.
- **`hook <name>`** runs the hook with `bash -c` at the repo root, only when the current `hooks`
  hash equals your recorded approval for this repo, and only when every origin is local. Changing
  one byte of any hook needs a fresh approval. Under `"read_only": true`, `seed` and `reset` are
  BLOCKED `env_hooks_read_only` (exit 2) before the approval is checked.

**Where approvals live.** `$HOME/.claude/selvedge/approvals.json` only (directory `0700`, file
`0600`, written atomically), keyed by the repo's identity (its `origin` remote URL with any
credentials removed, else the repo root's real path). Nothing inside the repo is ever read as an
approval. Honest limit: the file is user-scoped, so any process running as you, an agent with a
shell included, can write it; `env approve` itself refuses without a TTY. Second honest limit:
**the approval pins the hook command text, not the files it runs.** A hook that calls a repo script
(`node scripts/make-test-user.js`, `bash seed.sh`) runs that script as it is in the current
checkout, so a pull request that edits only the script changes what the approved hook does, even
under `--base`. `env approve` prints this limit with every approval prompt. Read the scripts a hook
calls before running it on a branch you did not write.

## `setup` commands

```
selvedge setup scan [--origin <o>] [--session <dir>]    gather the facts; writes nothing in the repo
selvedge setup snapshot <url> --session <dir> [--steps <prefix.json>]
                                                        a page's accessibility tree, read-only
selvedge setup answer <session> <question-id> <value>   record one answer the user gave
selvedge setup propose <session>                        the summary and the open questions
selvedge setup apply <session> --yes                    the only writer, after a yes
```

`setup` finds the settings `selvedge.json` needs from the repo and the running app, asks only what
it could not find, and writes only after a yes. No model runs in it:
[`/selvedge:setup`](#selvedgesetup-the-setup-scout) drives it from Claude Code, and the same
commands work by hand. Run them at the repo root. A refusal is a usage error: exit 2, said in plain
words on stderr, nothing written.

- **The session.** `scan` starts a session folder outside the repo (`selvedge-setup.XXXXXX` under
  the OS temp dir), writes `findings.json` there and prints it; the folder is the `session` field
  (and a `selvedge setup: session <dir>` line on stderr). `--session <dir>` continues one, which
  is how a scan picks up an answered origin or a confirmed remote one. The folder also holds the
  scout's `report.json`, `answers.json`, `proposal.json` and `snapshots.jsonl`. `scan`, `snapshot`
  and `propose` leave the repo's files and its `.gitignore` byte-identical; `snapshot`, `propose`
  and `apply` run only in the repo the session was scanned in.
- **`scan`** records, each with an `evidence` text: the existing `selvedge.json` (`absent`, `valid`
  with its sha256, or `invalid` with the reason); the port and the origin (`--origin`, else the
  existing file's first origin, else the answered origin, else the port `env init` would find in
  `package.json`); whether the app answers; the ready URL (an existing `ready.url` first, then the
  health paths `env init` tries, one GET each through the guard proxy); the env and config facts;
  suggestions from past runs; and `not_checked`, what it could not check. With the app not running
  the repo-only facts are still there, and `not_checked` lists the ready URL, the pages, the
  sign-in marker and the API calls. A reply the guard itself gave is never reported as the app's
  answer: a refused origin is "not checked", and an existing `ready.url` the guard refuses, or one
  on another origin than the scanned one that gives no answer, is listed under `not_checked` and
  stays as it is (an existing `ready.url` on another listed origin is tried on that origin when it
  is local or confirmed).
- **Env and config files.** `scan` reads `.env` and `.env.*` at the repo root and one directory
  below (never under `node_modules` or `.git`) and top-level `config/*.json`, and emits **key names
  only** (an env line is `KEY=value` or `KEY: value`), plus a host for a key whose name says it
  holds one (it ends in `HOST`, `URL`, `DSN` or another
  of `HOST_SUFFIXES` in `lib/setup-scan.mjs`; a value under any other key name is not read for a
  host): for a URL value only its hostname, never userinfo,
  path or query (a leading `jdbc:` is set aside first, a `;name=value` tail after the host is cut
  off, and a hostname that is not an address or shaped like a host is left out, as is one in
  mixed case under a scheme other than `http`, `https`, `ws`, `wss` or `ftp`, and one whose host
  part holds both a `;` and an `@`); for a bare value only what follows its
  last `@`, and only when that is shaped
  like a host (an address, a dotted name, or a short one-word name in one case; an opaque value is
  left out); for a `name=value` connection string (`host=db.internal user=app …`) only its `host=`
  or `server=` pair, when that is shaped like a host. `scan` itself emits no password, token or key value. A file that is a symlink, over
  256 KiB or not readable as its kind is not read: it is counted in `skipped` and named in the
  evidence. A host that is not
  local under a key naming a data store (`DB_HOST`, `DATABASE_URL`, `REDIS_URL`, …: `DATA_KEY` in
  the same file), or, under a key with one of those host suffixes, in a value that is itself a
  data-store address by its shape (a `jdbc:` URL, a connection string with a host pair), is the
  stated reason for proposing `"read_only": true`.
- **Past runs.** `scan` reads `.selvedge/runs.jsonl` and the run folders it names (`verdict.json`,
  `plan.json`), read-only, and turns a pattern seen in two or more runs into a suggestion that
  lists the run ids: a frozen plan that passed and later had a `step_failed` criterion ("the app
  probably changed; make a fresh plan"), `needs_auth` again ("the sign-in check is probably
  stale"), `side_effect_not_observable` whose detail names an HTTP status ("use a response read
  (`wait_response`)"). A suggestion is text: no `setup` command, `apply` included, changes a byte
  under `.selvedge/runs/` or of `runs.jsonl`.
- **`snapshot`** is [`selvedge snapshot`](#snapshot) under a config built in memory: the existing
  `selvedge.json`'s origins when that file is valid, plus the origin the scan worked on when it is
  local or confirmed, always with `"read_only": true` and no hooks. So every page goes through the browser guard and only
  GET, HEAD and OPTIONS reach the app; a request the guard refused is still listed in `requests`
  with its method and path. Each call is one line of `<session>/snapshots.jsonl` and counts against
  `SELVEDGE_SNAPSHOT_BUDGET`.
- **A remote origin** gets no request until you confirm it: `scan` sends none (its ready URL goes
  under `not_checked`), `snapshot` refuses and launches nothing, and the first open question is
  `confirm_remote_origin`. Confirmed means `selvedge setup answer <session> confirm_remote_origin
  <that exact origin>`, or an existing `selvedge.json` that lists it with `"allow_remote": true`
  (never asked again). Then the looking is read-only, and the proposal sets `"allow_remote": true`,
  `"allow_remote_mutation": false` and `"read_only": true`.
- **Questions** are decided by `propose`, never by a model: a setting with evidence, or one the
  existing file sets and the scan does not contradict, is never a question. Each is `{id, sentence,
  found, why, options, suggested}`: one plain sentence ending in `?`, what was found, why it
  matters, the suggested answer first. The ids are a closed list, printed by `selvedge setup help`.
  `write`, the final confirmation, is always open and is answered only by `apply --yes`, so the
  last line `propose` prints, `setup: needs_owner (<n> questions)`, never counts zero.
- **`answer`** records one answer in `<session>/answers.json` and is that file's only writer. An
  id outside the list, or a value in the wrong form, exits 2 and records nothing; the message
  names the form it wants.
- **`propose`** reads `findings.json`, `answers.json` and the scout's `report.json` when there is
  one (pages, the sign-in page and a signed-in marker, API calls as method and path, proposed
  hooks; every part optional, and a report that is not a JSON object is left out and listed under
  "Could not check"). It writes `<session>/proposal.json` and prints one summary: Found, Could not
  check, the proposed `selvedge.json` (a new file) or, for an existing valid file, only the
  proposed edits, each with its reason (`ready.url: <old> → <new> (…)`; a setting that still
  matches is neither listed nor asked about), Proposed hooks, the planner hints, Suggestions from
  past runs, Answers given, Open questions. Before any of the report is printed or written, every
  env-file value of 8 or more characters (`SECRET_MIN_LENGTH`) that is not an emitted host is replaced in it by
  `[redacted]`, in each of these forms: the whole value; a quoted value without its quotes
  (whether or not a comment follows); each line of a multi-line quoted value; a value with its
  backslash escapes resolved; an unquoted value up to its first `#` (where dotenv ends it); the
  user name and the password of a URL, a `jdbc:` URL or a `user:pass@host` value on
  their own; what follows the `=` of each `name=value` pair in it, pairs split on `?`, `&`, `;`,
  `#` and white space (a URL's query, a `host=… password=…` connection string; the last two forms
  as written and percent-decoded); and every string or number in a `config/*.json`
  file, inside arrays and at any depth, in the same forms. A value that is only an origin (scheme,
  host, port), a local host name and the value of a `host=` or `server=` pair are
  left as they are, so the app's own URLs stay whole. Honest limit: that list is all of it. Any
  other part of a value (a path segment, a pair value in quotes, half a token), a value or form
  shorter than 8 characters, a value
  the page shows transformed, and the values of a file `scan` could not read (named in the env
  evidence) are not redacted.
- **Answers are remembered.** A later `setup` with nothing changed proposes no edit and asks only
  `write`. An answered origin, ready URL or sign-in text is a setting of `selvedge.json`;
  `data_disposable` is written as an explicit `"read_only"` (`false` for yes, `true` for no); and
  the two answers that set nothing, `ready` = `none` and `sign_in_check` = `skip`, are kept in
  `.selvedge/setup-answers.json` (`{schema_version, declined: [question id]}`), setup's own note:
  only `apply` writes it, only the next `propose` reads it back (shown under Answers given as
  "kept from the last setup"), and no planner is handed it. A note that is missing, not a JSON
  object, too large or not a regular file (a symlink is never followed) counts as no note, and the
  questions are asked again; delete the file to be asked again. A remembered `none` or `skip`
  counts only while `selvedge.json` leaves that setting unset: once the file sets a `ready.url` or
  a sign-in check, the scan judges it, and a `ready.url` that no longer answers is asked about.
- **`apply <session> --yes`** is the only command that writes in the repo. It is refused (exit 2,
  nothing written) without `--yes`, with a setting question still open, when `proposal.json` is
  not the summary of the current findings and answers (run `propose` again after the last
  `answer`), when `selvedge.json` changed since the scan (its sha256), and when the existing file
  is not valid. Then it adds the `.selvedge/` ignore line as `env init` does (that notice keeps its
  `selvedge env:` prefix), writes `selvedge.json` (a new file is created exclusively; an existing
  one is replaced whole-or-not-at-all with only the shown edits, every other key as it was) and
  rebuilds `.selvedge/profile.json` whole, never merged with an older one, and rewrites
  `.selvedge/setup-answers.json` (see "Answers are remembered" above). Nothing under
  `.selvedge/runs/` and no byte of `runs.jsonl` is touched.
- **What goes where.** `selvedge.json` gets only the safety settings: `origins`, `allow_remote`,
  `allow_remote_mutation`, `read_only`, `ready` and `auth.signed_in_check`; a new file gets
  `"read_only": true`, or `"read_only": false` when you answered that the data is disposable, and
  it passes `selvedge env check`. Hooks the scout proposes are printed as text under "Proposed hooks" and
  never written: adding and approving one stays with you and `selvedge env approve`.
  `.selvedge/profile.json` holds the planner hints and is never committed (`.selvedge/` is
  ignored): `{schema_version, generated_at, origin, pages: [{path, shows, evidence}], api_calls:
  [{method, path, after}], sign_in: null | {page, marker}}`, `shows` one
  of `list`, `count`, `form`, `detail`, `other`. [`selvedge plan`](#plan-commands) hands it to its planner.

## `criteria` commands

```
selvedge criteria from-pr <n> [--source <label>]     the list under the PR body's "Acceptance criteria" heading
selvedge criteria from-md <file> [--source <label>]  a markdown list
selvedge criteria from-text [--source <label>]       stdin: a list, or one criterion per line
selvedge criteria check <criteria.json>              testable / vague, with a rewrite for each vague one
```

- **`from-*`** print `criteria.json` on stdout: `{"schema_version": 1, "source": null, "criteria":
  [{"id", "text"}]}`, pretty-printed with 2 spaces and a trailing newline. `from-pr` reads the PR
  body with `gh pr view <n> --json body` and takes the list under the first heading (a `#` heading
  or a bold line) whose title contains "Acceptance criteria". `from-md` takes that section's list
  when the file has one, else every top-level list item. `from-text` does the same, and with no
  list at all takes each non-blank line. No criteria found exits 2 `criteria_not_found`.
- **The same criteria give the same bytes**, whatever the input. Each text is normalized (list and
  checkbox markers and surrounding whitespace stripped, inner whitespace collapsed) and its `id` is
  `c-` plus the first 12 hex of sha256 of that text. `source` stays `null` unless you pass
  `--source <label>`; where the criteria came from is printed on stderr instead. An indented line
  or a nested item is folded into its parent criterion.
- **`check`** prints `testable <id>` or `vague <id> ("<phrase>"): rewrite: <a testable shape>` per
  criterion. The check is deterministic: a criterion is vague when it uses one of `works well`,
  `looks good`, `looks right`, `looks nice`, `user-friendly`, `intuitive`, `as expected`,
  `properly`, `correctly`, `seamless`, and carries no quoted literal and no digit. A vague criterion
  is never planned: a plan lists it under `not_planned` with `criterion_not_testable` and a rewrite.

The JSON Schema is [`schemas/criteria.schema.json`](schemas/criteria.schema.json).

## `snapshot`

```
selvedge snapshot <url> [--steps <prefix.json>] --run-dir <dir> [--base <ref>]
```

Opens `<url>` in the guarded browser (a fresh browser and context per call), runs an optional
prefix of plan steps, and prints the page's accessibility tree as one JSON object:
`{"schema_version": 1, "url", "steps_run", "failed_step", "error", "aria_snapshot"}`. A planner
uses it to see a page in the state a criterion needs (a dialog open, a form filled) before it
writes locators: content that appears only after a click is not in the tree until a prefix clicks.

- **The prefix** (`--steps`) is a JSON array of at most 15 `goto`, `click`, `fill`, `select`,
  `check`, `press`, `wait_for` and `request` steps (never `read`, `expect` or `wait_response`), checked by the same
  step validator as a plan. A `request` in a prefix that is not a `GET` goes only to a local
  origin (`localhost`, `127.0.0.1`, `[::1]`): a planner may try a request on the app it runs, as it
  may click a form's submit button, and it counts as a plan-time action; to a remote origin it is
  `plan_invalid` `prefix_mutation_refused`. Every request goes to the origin of the page
  it is sent from (`<url>`, or the last prefix `goto`). With one, the output also holds
  `"replies"`: one `{step, method, url, status, content_type, headers, body, truncated}` per request that
  replied, `body` the first 2 KiB of the reply text, redacted like `aria_snapshot`. With an action
  (`click`, `fill`, `select`, `check`, `press`, or a `request` that is not a `GET`) in the prefix,
  the output also holds `"requests"`: one `{step, method, path, status}` per request the page
  started after the first prefix action, in start order, `step` the 0-based index of the last
  prefix action started before it (as a run's `wait_response` after that action would see it),
  `path` the URL's path without its query (redacted like `aria_snapshot`), and `status` null when
  no response came before the tree was read. It holds no body, no header and no query value, so a
  planner can name in a `wait_response` a request it saw an action send. A `fill`/`select` value may be `{{NAME}}`, read from the environment; an
  unset name is `BLOCKED placeholder_unset`. The value is never printed: every resolved value is
  shown as its `{{NAME}}` in `aria_snapshot`, `error` and on stderr (found as given and as
  Playwright's YAML/JSON quoting and whitespace normalization print it — a page that shows the
  value cut, re-cased or otherwise transformed still shows it). **Open item:** any
  environment variable name resolves, not only names a plan declares, so whoever may run
  `snapshot` (a planner included) can make the page hold any variable's value; the redaction keeps
  the plain value off the output, nothing more. The value of every variable `auth.env` names is
  redacted the same way, prefix or not, so a page that shows a credential hands a planner
  `{{NAME}}`.
- **Before any browser launches** it refuses an unlisted `<url>`, prefix `goto` or prefix `request` origin
  (`BLOCKED host_not_allowed`), a bad prefix (`plan_invalid`, one stderr line per problem), and a
  missing Playwright (`BLOCKED playwright_unavailable`).
- **The budget.** `--run-dir` (or `SELVEDGE_RUN_DIR`) is required: every call appends one line to
  `<dir>/snapshots.jsonl` — `{ts, origin, prefix_steps, plan_time_actions, browser_launched,
  outcome, failed_step}`, the steps as given (a `{{NAME}}` stays literal), no page text — and a
  call past `SELVEDGE_SNAPSHOT_BUDGET` calls (default 20) per run folder prints
  `NOT_VERIFIABLE exploration_budget` and exits 3. `plan_time_actions` counts the action steps
  (`click`, `fill`, `select`, `check`, `press`) the browser attempted: state a planner changed in
  the app before the run. With `SELVEDGE_RUN_DIR` set, a `--run-dir` naming another folder is a
  usage error, so a call cannot be counted outside the folder it was given.
- **The config source.** `SELVEDGE_BASE` (which `plan` sets for its planner) pins where the
  allowlist is read: `<ref>:selvedge.json`, or the working tree when it is empty. A `--base` naming
  another source is a usage error.
- **A failing prefix step** exits 1 with `failed_step` (0-based), the error's first line, and the
  tree as it was at that step.

### How Playwright is found

Selvedge ships no `node_modules`. `snapshot` and `run` load Playwright from `SELVEDGE_PLAYWRIGHT_MODULE` (the
path of an importable entry, e.g. `<dir>/node_modules/playwright/index.mjs`) when it is set, and
from nowhere else; otherwise from the target project's own `node_modules`, resolved from the repo
root's `package.json` as the project's own code would. Neither ⇒ `BLOCKED playwright_unavailable`.
In a project without it: `npm i -D playwright` then `npx playwright install chromium`.

## `plan` commands

```
selvedge plan <criteria.json> [--base <ref>]          --init, the planner, --validate, --freeze in one go
selvedge plan --init <criteria.json>                  a new run folder holding criteria.json
selvedge plan --validate <plan.json> [--criteria <criteria.json>] [--base <ref>]
selvedge plan --freeze <run-dir> [--base <ref>]       lint, stamp plan_revision, hash
```

`--init`, `--freeze` and the bare form print the run folder's path on stdout; the rest goes to
stderr. `--base <ref>` reads the origin allowlist from `<ref>:selvedge.json`, as
`env check --base` does.

**The run folder** is `.selvedge/runs/<run-id>/` at the repo root, run id
`<UTC YYYYMMDDTHHMMSSZ>-<6 hex>`. It holds:

- `criteria.json` — a byte copy of the criteria the plan answers.
- `planner-input.json` — what the planner got: the testable criteria only, the allowed origins,
  `criteria_sha256`, the CLI path, the run folder, the snapshot and token budgets, and `env_names`
  (the names `auth.env` lists, never their values: the `{{NAME}}`s a run can resolve, such as a
  sign-in's email and password). With no names listed, the planner may sign in with literal
  made-up values (or a demo account the app shows) only when a snapshot proved they reach the
  signed-in page; otherwise it writes `{{NAME}}` values, which a run reports as BLOCKED
  `placeholder_unset`.
- `snapshots.jsonl` — one line per `snapshot` call made for this folder.
- `planner-usage.json` — the planner's `{"input_tokens", "output_tokens"}`, when it reported them.
- `plan.json` — the plan, rewritten once at freeze with `plan_revision` stamped.
- `plan.sha256` — `<hex>  plan.json`, the sha256 of plan.json's bytes as written (the same line
  `shasum -a 256 plan.json` prints). Its presence means the folder is frozen.
- `freeze.json` — `{schema_version, ts, run_id, criteria_sha256, plan_sha256, plan_revision,
  plan_time_actions, planner_tokens, planner_token_budget, config_base}`. `config_base` is the
  `selvedge.json` source the plan was frozen against: the `--base <ref>` given to `plan` or
  `plan --freeze`, exactly as passed, or `null` when none was (the working tree). `run` reads
  `selvedge.json` from that same source (see [`run` and `verdict`](#run-and-verdict)).

**Freezing** always runs the lint first: an invalid plan is never hashed (`plan_invalid`, no
`plan.sha256`). The bare form first sets aside each criterion whose own steps broke the lint: it
moves to `not_planned` with `criterion_plan_invalid` (NOT_VERIFIABLE), its problem lines as the
`detail`, and the other criteria freeze; a problem with the plan as a whole still fails it.
`--freeze` and `--validate` stay strict. A frozen folder is never written again: `--freeze` on it exits 2
`already_frozen` and changes nothing. A new plan for the same criteria goes in a new folder
(`--init`), and its `plan_revision` is 1 + the `event: "freeze"` lines in `.selvedge/runs.jsonl`
with the same `criteria_sha256`, so every re-plan is a numbered revision. Each freeze appends one
line to `.selvedge/runs.jsonl`: `{"event": "freeze", ts, run_id, criteria_sha256, plan_sha256,
plan_revision, plan_time_actions, planner_tokens, config_base}`. The count is read, not locked: the
trail is an audit record, not a lock. `config_base` is in both records so the freeze covers it: a
`freeze.json` whose `config_base` is changed, added or deleted no longer matches its freeze line,
and `run` refuses it `plan_modified` like an edited plan.

**Plan-time actions.** The sum of `plan_time_actions` over the folder's `snapshots.jsonl` is
recorded at freeze as `plan_time_actions` in `freeze.json` and in the `runs.jsonl` freeze line, so
a later run can say how much the planner changed in the app before it.

**The planner** (the bare form only):

- Vague criteria (the `criteria check` pre-check) are **never sent** to the planner. `plan` itself
  lists each under `not_planned` with `criterion_not_testable` and its rewrite. With no testable
  criterion at all, no planner runs.
- `SELVEDGE_PLANNER`, when set, is a command run with `/bin/sh -c` at the repo root. It reads
  `$SELVEDGE_CRITERIA` (`planner-input.json`), writes the plan to `$SELVEDGE_PLAN_OUT`, may call
  `$SELVEDGE_BIN snapshot …` (the run folder is `$SELVEDGE_RUN_DIR`, so each call counts against the
  folder's budget, and `$SELVEDGE_BASE` is the plan's `--base`, empty for the working tree, so each
  call reads the allowlist the plan is checked against), and may write `{"input_tokens": N, "output_tokens": M}` to
  `$SELVEDGE_PLANNER_USAGE`. When the app profile is usable (below), `$SELVEDGE_PROFILE` is its
  path. It comes from your environment, never from a file in the repo.
- Unset, the default is `claude -p <prompt> --output-format json --model <model> --allowedTools
  "Bash(<selvedge bin> snapshot:*)" "Bash(<selvedge bin> plan --validate:*)"` (it may look at pages,
  and lint its own plan from stdin against the run folder's `criteria.json` before returning it), with the fixed prompt
  [`prompts/planner.md`](prompts/planner.md) followed by `planner-input.json` and, when the app
  profile is usable, by its JSON as a last block. The plan is the JSON
  object in the result text; the result's `usage` is recorded (input tokens include cache reads
  and writes). Honest limit: `--allowedTools` admits only `snapshot` and `plan --validate`, but `claude` also applies
  your own settings, so a tool they allow is allowed to the planner too.
- A planner that cannot start (no `claude` on `PATH` included), exits non-zero, or leaves no plan
  is `planner_failed` (exit 2). What it wrote stays in the folder: fix `plan.json` there and run
  `selvedge plan --freeze <run-dir>`.
- **The app profile** is `.selvedge/profile.json` at the repo root, the planner hints
  [`selvedge setup apply`](#setup-commands) writes. When it exists and is a JSON object of at most
  64 KiB, the default planner's prompt ends with one more block, `## App profile (hints,
  .selvedge/profile.json)`, holding the file's JSON, and a command planner gets the file's path in
  `$SELVEDGE_PROFILE`. It is hints only: it never chooses a planner, an origin or a tool, a
  locator still comes from a snapshot, and the lint and the browser guard treat the plan like any
  other. It is read from the working tree whatever `--base` is, and it is text the planner reads,
  so treat a profile you did not generate as you would any prompt. With no file, the prompt is
  exactly the one without it, nothing is printed, and no `SELVEDGE_PROFILE` reaches the planner,
  even when your own environment had one. A file that is over the limit, is not a JSON object, is
  not a regular file (a symlink is never followed) or cannot be read counts as absent, with one
  `note:` line on stderr; it is never `planner_failed`.

### The lint (`--validate`)

Lints a `plan.json` against the run folder's `criteria.json` (the file beside the plan unless
`--criteria` names another) and `selvedge.json` (the working tree, or `<ref>:selvedge.json` with
`--base`, as `env check --base` reads it). It lists **every** problem, one stderr line each:
`plan_invalid: <criterion id | (plan)>: <code>: <detail>`, and exits 2 when there is any.

A plan is `{"schema_version": 1, "target": "web", "criteria_sha256", "plan_revision"?, "origins",
"steps_by_criterion": {"<id>": {"interpretation", "polarity", "unverified_assumptions", "steps"}},
"not_planned"?: [{"id", "reason", "rewrite"?, "detail"?}]}`. `polarity` is `positive` or
`negative`; each assumption is `{"text", "material"}`; a `not_planned` reason is
`criterion_not_testable` (with a non-empty `rewrite`), `side_effect_not_observable` (with a
non-empty `detail` naming the pages looked at), `exploration_budget`, or `criterion_plan_invalid`
(with a non-empty `detail`; `plan` writes it when it sets a criterion aside). The JSON Schema is
[`schemas/plan.schema.json`](schemas/plan.schema.json).

Step types (no field beyond these is accepted):

- `goto` — `url`; its origin must be in the plan's `origins` and allowed by `selvedge.json`.
- `click` — `locator`.
- `fill` — `locator`, `value` (a literal, or `{{NAME}}` read from the environment at run time).
- `select` — `locator`, `value` (as `fill`).
- `check` — `locator`, optional `checked` (true or false).
- `press` — `key`, optional `locator`.
- `wait_for` — `locator`, `state` (`attached`, `detached`, `visible`, `hidden`).
- `wait_response` — `method` (`GET`, `POST`, `PUT`, `PATCH`, `DELETE`), `url` (absolute; a `*` in
  its path stands for any run of characters within one path segment, as in `<origin>/api/items/*`;
  its query is ignored). It sends nothing: it catches the response a page action set off (**The
  `wait_response` step**, below). Its origin must be in the plan's `origins`
  and allowed by `selvedge.json`, but may differ from the page's (a page may call another allowed
  origin). It follows an action in the same criterion (`response_without_action`), is never in a
  snapshot prefix, and is not an action itself.
- `request` — `method` (`GET`, `POST`, `PUT`, `PATCH`, `DELETE`), `url`, optional `json` (a plain
  JSON object body, not for `GET`, at most 6 deep and 64 leaves; a string leaf is a literal or
  `{{NAME}}`), or optional `body` instead (a raw text body, not for `GET`, at most 8192
  characters, sent as given: text/plain unless `headers` name a content-type), and optional
  `headers` (at most 16, name to string; values literal or `{{NAME}}`; a header `fetch` forbids
  page code to set, such as `Cookie`, `Host`, `Origin`, `Referer`, `Sec-*` or `Proxy-*`, is
  refused, since the browser would drop it). Its origin must be in the plan's `origins`,
  allowed by `selvedge.json`, and the origin of the page the criterion is on at that point (the last
  `goto` before it): a cross-origin fetch would depend on the app's CORS policy, not on Selvedge. A
  request whose method is not `GET` is an action (rule 1 and the negative baseline apply to it).
- `read` — `property`: `text` (the element's visible text as written: CSS `text-transform` is
  switched off while it is read, so a heading styled uppercase reads as the snapshot shows it),
  `value`, `checked`, `count`, `attribute:<name>` (each with a `locator`), or with no locator:
  `url`; `focused` (the element holding keyboard focus, as its accessibility-tree line such as
  `button "Save"`, or no value when focus is on no element);
  `response_header:<name>` (a header of the last reply, any case, or no value when it is absent;
  `Set-Cookie` is never visible to the page, so read `cookie_attribute` instead, or
  `response_set_cookie` for a reply a `wait_response` caught, whose headers never hold `Set-Cookie`,
  `Cookie` or `Authorization`);
  `response_set_cookie:<name>` (whether the reply a `wait_response` caught set that cookie: `set`
  plus the `HttpOnly`, `Secure` and `SameSite=<Strict|Lax|None>` flags present, as
  `set; HttpOnly; SameSite=Lax`, or `not set`; never its value; no value for a `request` step's
  reply, whose `Set-Cookie` page code never sees);
  `cookie_attribute:<name>:<attribute>` (`http_only` or `secure`, a boolean; `same_site`, `path`
  or `domain`, a string; never the value; no value when there is no such cookie);
  `response_status` (a number), `response_text` (the body, as text, trimmed like `text`; a body
  cut at 64 KiB reads no value, as every body read of that reply does, since a text past the cut
  can be neither found nor ruled out), `response_json_each:<array pointer>|<item pointer>` (the
  value at the item pointer in every element of the array, as JSON text such as
  `["Soccer","Tennis"]`; an empty array pointer is the body itself and an empty item pointer the
  whole element; no value when it is not a non-empty array or when any element lacks the item,
  never a `null` in its place, so "the key is returned as null" and "the key is left out" never
  read alike and `absent` on it is never vacuous; "the reply never returns `contactEmail`" is
  `response_json_each:/posts|` then `absent "\"contactEmail\""`), `response_json_length:<pointer>`
  (the array's length) or `response_json:<JSON Pointer>` (an
  [RFC 6901](https://www.rfc-editor.org/rfc/rfc6901)
  pointer into the parsed body, e.g. `response_json:/0/createdBy/name`: a string, number or
  boolean, or no value when the body is not JSON or the pointer names nothing, null, an object or
  an array) of the last `request` or `wait_response` before it; or `cookie:<name>`, a fingerprint of that cookie
  (`sha256:` and 16 hex digits of its value's sha256, or no value when it is absent), never the
  value. Optional `at_load: true` judges the `expect` after it on the read as taken, with no stable
  wait: the state right after the page loaded ("Price reads pending as /slow loads"). It is allowed
  only before the criterion's first action, in a positive criterion, checked with `equals`,
  `contains` or `matches` (`at_load_misused`); a value the page replaced before `goto` returned
  is not seen.
- `expect` — `op` and `value`, compared with the last read: `equals`, `contains`, `absent` (the
  value read does not contain the text: "the page does not show 14-day"; it still needs a value
  read, so an empty read is NOT_VERIFIABLE and a locator that matches nothing fails its step),
  `matches` (a regular expression), `gt`, `lt`, or `changed_from` (a boolean: whether the last read must differ
  from the previous read of the same locator and property, a negative criterion's baseline form).

A locator is exactly one of `{"role", "name"?, "exact"?}`, `{"label"}`, `{"text"}` or
`{"testid"}`: Playwright role, label, text and test-id locators, never CSS or XPath.

**The `request` step** is sent as a `fetch` from inside the page: the runner runs one fixed,
runner-owned function through `page.evaluate`, with the method, URL and body passed as arguments,
never as source. So it leaves through the browser, and both guard layers check it as they check
the page's own requests (see [The browser guard](#the-browser-guard)); the context's cookies go
with it (a stored sign-in session included). Playwright's `context.request` is never used, and
neither is an HTTP client in Node: `context.request` skips `context.route`, so the route layer's
`host_not_allowed` and `remote_mutation_refused` would not apply to it. A request the guard
refuses is BLOCKED with the guard's reason. The criterion keeps its last reply (status, up to
64 KiB of text, content type) for the `response_*` reads after it; no reply value is carried into
a later step (write a seeded id into the plan instead). The evidence line of a request records its
method, url, the top-level keys of its `json` and the reply's status, never the body (a `json`
or a raw `body`) and never the request `headers`.

**The `wait_response` step** reads the reply the page's own action got, where a `request` step
shows only what the server does with a request the plan built: "a wrong password gets a 401" is a
click on Sign in, `wait_response` `POST` `<origin>/api/login`, `read response_status`, `expect
equals 401`. It never sends a request. The runner watches the page's own `request` and `response`
events from before the criterion's first step, and tags each request with the last action started
before it, so a response that lands before the `wait_response` step itself starts is still caught.
The step waits up to the step timeout for the first response matching its method and URL whose
request started after the criterion's last action before it, and that response becomes the
criterion's last reply: every `response_*` read applies to it unchanged, the 64 KiB cut and the
redaction included. Its headers never hold `Set-Cookie`, `Cookie` or `Authorization`, as an
in-page `fetch` reply's never do, so `response_header:set-cookie` reads no value and
`response_set_cookie:<name>` names the cookie's flags instead. When nothing matches in time there
is no reply, and when the first matching request (by start order) does not answer in time a
later-started one is not read in its place: a response read after it reads no value (NOT_VERIFIABLE `no_value_read`), never PASS
and never a failed step. A response a guard layer answered is BLOCKED with that layer's reason, as
for a `request`. The evidence line of a `wait_response` records the plan's method and URL (its
query left out), the caught response's path and status, how many responses had matched by the end
of the step, and what its body is (`json`, `not_json`, `empty` or `truncated`), never the body, a
header value or a query value.

Plan-lint problems (the codes after `plan_invalid:`):

- `missing_final_read_expect` — a criterion's steps do not end in `read` then `expect` (a value read after the last action).
- `existence_only_expect` — an `expect` on a `cookie:<name>` read that is not `changed_from` against an earlier read of the same cookie (a cookie read is a fingerprint, so "a cookie exists" is "it changed from its baseline"); or the final `expect` checks only existence or visibility (`visible`, `hidden`, `exists`, `attached`, `detached`, or `read count` then `gt 0`), or holds for any value read (`contains` or `absent` a blank string, `matches` a pattern that matches the empty string or every one of a fixed set of unlike one-line texts, as `.`, `\S`, `^.+$` or `..` do, while a format such as `^[a-z0-9-]+$` or `^\d+$` passes, or `read count` then `lt`); or any `expect matches` whose pattern hides an absence in a negative lookahead over the whole text (`(?![\s\S]*x)`, `(?!.*x)`): use `absent`.
- `unknown_step_type` — a step `type` that is not one of the step types above.
- `unknown_field` — a field a step, a criterion entry or the plan does not have.
- `invalid_locator` — a locator that is not exactly one role, label, text or test-id form (CSS, XPath and any other key are refused).
- `code_like_content` — a step string that looks like code: `=>`, `function(`, `<script`, `javascript:`, `${`, a backtick, `eval(`, `document.`, `window.`, `require(`, `import `.
- `origin_not_allowed` — a `goto`, `request`, `wait_response` or plan origin not allowed by `selvedge.json`, a `goto`, `request` or `wait_response` origin not in the plan's `origins`, or a `request` to an origin other than that of the page it is sent from (its last `goto`).
- `missing_interpretation` — a planned criterion with no one-sentence `interpretation`.
- `missing_polarity` — a planned criterion whose `polarity` is not `positive` or `negative`.
- `invalid_assumptions` — `unverified_assumptions` is not an array of `{"text", "material"}`.
- `negative_without_baseline` — a negative criterion with no `read` before its first action (`click`, `fill`, `select`, `check`, `press`, or a `request` that is not `GET`).
- `negative_absence_only` — a negative criterion whose only check is that an element is absent or hidden (final `read count` + `expect equals 0`, or a `wait_for` `hidden` as the last check).
- `vague_criterion_planned` — a vague criterion has steps; it belongs under `not_planned`.
- `criterion_unaccounted` — a criterion of `criteria.json` that is neither planned nor `not_planned`, or a planned id that is not in `criteria.json`.
- `criteria_sha_mismatch` — `criteria_sha256` is not the hash of the run folder's `criteria.json`.
- `prefix_step_not_allowed` — a snapshot prefix holds a `read`, `expect` or `wait_response` step.
- `prefix_too_long` — a snapshot prefix has more than 15 steps.
- `prefix_mutation_refused` — a snapshot prefix holds a `request` whose method is not `GET` to a remote (not local) origin.
- `response_without_request` — a `read` of `response_status`, `response_text` or `response_json:…` with no `request` or `wait_response` step before it in the criterion.
- `response_without_action` — a `wait_response` step with no action step (`click`, `fill`, `select`, `check`, `press`, or a `request` that is not a GET) before it in the criterion: it catches the response an action set off.
- `at_load_misused` — a `read` with `at_load: true` after an action, in a negative criterion, or checked by an `expect` other than `equals`, `contains` or `matches`.
- `invalid_not_planned` — a `not_planned` entry with an unknown id or key, an unknown reason, a duplicate, a criterion that is also planned, `criterion_not_testable` without a rewrite, or `side_effect_not_observable` or `criterion_plan_invalid` without a detail.
- `plan_schema_violation` — the plan or a step is malformed: not JSON, a missing or wrongly typed value, an unknown `op`, `state` or `read` property.

## `run` and `verdict`

```
selvedge run [--base <ref>] [--trace] [--non-interactive] <run-dir>
                                                  execute a frozen run folder's plan.json
selvedge run --replay <frozen-run-dir> [--base <ref>] [--trace] [--non-interactive]
                                                  run that frozen plan again, in a new run folder
selvedge verdict <run-dir>                        re-derive verdict.json from the folder's files
```

**`selvedge run`** executes the frozen `plan.json` in the guarded browser. No model is called: every
step is a typed plan step, and the runner writes every evidence line itself. A folder runs once.
Each of these exits 2 before anything is written or launched, in this order: a usage error
(including a bad `SELVEDGE_ENTRY`, `SELVEDGE_RUN_BUDGET_MS` or `SELVEDGE_STEP_TIMEOUT_MS`),
`not_frozen` (no `plan.sha256` or `freeze.json`; for `--replay`, no `criteria.json` either),
`already_run` (`evidence.jsonl` or `run.claim` exists),
`plan_modified` (the sha256 of `plan.json`'s bytes is not the one `plan.sha256` records, or not the
one the folder's own `event: "freeze"` line in `runs.jsonl` records, so a `plan.json` and
`plan.sha256` edited together are still refused; so is a `freeze.json` whose `config_base` is not
the freeze line's, or is neither a string nor null), `base_mismatch` (`--base <ref>` given, but not the source the folder records),
then a `selvedge.json` reason (including an `auth.signed_in_check` locator that is CSS or XPath:
`config_schema_violation`, and `base_config_unreadable` for a recorded ref that cannot be read).
The run then claims
the folder by creating `run.claim` exclusively, before any hook runs: of two runs started together
on one folder, one goes on and the other is `already_run` without running a hook. The claim is
removed when the run ends; a run killed outright leaves it, and the folder reads as `already_run`
until it is removed. After that, the planner-token budget (`freeze.json`'s planner tokens above
`SELVEDGE_PLANNER_TOKEN_BUDGET`) or a hook that is not approved makes every criterion BLOCKED
(`budget_exceeded`, `env_hooks_unapproved`, or `env_hooks_read_only` under `"read_only": true`) and
nothing launches. Approved `reset` then `seed` hooks
run before the first browser, each through `selvedge env hook`, and the run's `data_state` is
`managed`; with neither hook it is `unmanaged` and `plan_time_actions` (what the planner's snapshots
did to the app) is carried into the verdict. A hook that runs and fails exits 1 and writes no
evidence (the claim is removed), so the folder can run again. With a `ready` key, its URL is polled
after the hooks and before anything launches; one that never answers its status within `timeout_s`
makes every criterion BLOCKED `target_not_ready` (see [`selvedge.json`](#selvedgejson)). With `auth.signed_in_check` set, the
sign-in is checked once after the hooks and before the first criterion; a failed check makes every
criterion BLOCKED `needs_auth` (see [`auth` and the sign-in check](#auth-and-the-sign-in-check)).

**Which `selvedge.json` a run reads.** The one the plan was frozen against, recorded at freeze as
`config_base` (in `freeze.json` and the freeze line): the origins allowlist, the hooks' command
text, the `ready` check and the sign-in check all come from it, so a pull request cannot change its
own allowlist, its hooks' command text, `read_only`, `ready` check or sign-in check between `plan
--base <ref>` and `run` (a hook's repo script still runs from the checkout: see the limit under "Where
approvals live" in [`env` commands](#env-commands)). (The run,
step and planner-token budgets come from environment variables, not `selvedge.json`, so the recorded
base does not pin them.)

- A plan frozen with `--base <ref>` reads `git show <ref>:selvedge.json` in the repo that holds the
  run folder, never the working tree, and stderr says `config source: <ref> (git show
  <ref>:selvedge.json), recorded at freeze; read at commit <sha> for this whole run`. Each hook
  runs as `selvedge env hook <name> --base <sha> --base-name <ref>`, so the hook command text that
  runs and the approval it needs are the base config's (a script that command calls is still the
  checkout's copy). A ref that can no
  longer be read (a deleted branch, no `selvedge.json` at it) exits 2 `base_config_unreadable`
  before the folder is claimed: nothing is written and no hook runs.
- The ref is read as recorded, not resolved to a commit at freeze: a branch that moves between
  `plan` and `run` reads its new tip (still never the pull request's head). Pass a commit sha to
  `--base` to pin it. Within one run it is resolved to a commit once, at the start, and the run's
  own read and every hook read that commit, so a branch that moves while the run is under way
  cannot give a later hook a newer `selvedge.json`. Records and messages keep the ref name.
- A plan frozen without `--base` (`config_base: null`) reads the working-tree `selvedge.json` as
  before, with no extra stderr line.
- A folder frozen before `config_base` was recorded (neither record has the key) reads the working
  tree and prints one stderr line, `<run-dir> records no config source …`; it never fails for the
  missing record. Re-plan it to record a source.
- `--base <ref>` on `run` (and `run --replay`) is an assertion, never an override: when it is not
  exactly the recorded `config_base` (a folder recording `null` or nothing included) the run exits
  2 `base_mismatch` before anything is claimed or created; when it matches, the run goes on.
- Approving hooks for a base-frozen plan: approve the base config's hooks with `selvedge env approve
  --base <ref>`. The approval store holds one hooks hash per repo, so that approval replaces a
  working-tree approval (and the reverse); with only the working-tree hooks approved, a base-frozen
  run is BLOCKED `env_hooks_unapproved` and no hook runs; its stderr names the command to run,
  `selvedge env approve --base <ref>` (`env hook` and `env check` with `--base` print the same).

Each criterion runs in its own fresh guarded context: no cookie or storage carries from one to the
next (with a stored sign-in session, each starts from that same saved session). A `goto` or `request` origin `selvedge.json` no longer allows is BLOCKED `host_not_allowed`, a `request` a guard layer refuses while it runs, or a response a `wait_response` catches that a guard layer answered, is BLOCKED with that layer's reason (`host_not_allowed`, `remote_mutation_refused`, …), an unset
`{{NAME}}` is BLOCKED `placeholder_unset`, and a criterion under the plan's `not_planned` is
NOT_VERIFIABLE with the plan's reason. A step that throws (a locator matching nothing or more than
one element, a hidden or covered click target, a step timeout) is BLOCKED `step_failed` with its
0-based `failed_step`, and nothing after it runs; three action steps in a row that leave the page
unchanged (same url and accessibility tree) are BLOCKED `stuck_screen`. The other criteria still
run.

**The stable wait.** Every `expect` after a read waits before it is judged, whether its first read
would match or not (a check that the page did *not* change would otherwise PASS on a read taken
before an in-flight request landed): first the
network goes idle (no request in flight for 500 ms), then the DOM settles (two equal reads of the
page 500 ms apart), both within 5 s; the criterion's last `read` then runs again and the `expect`
is judged on that value. Its evidence lines say `stable_wait: true`. Honest limit: a value that
arrives by a timer alone, with no request and a DOM unchanged for longer than the settle time, is
not waited for.

**What a run leaves in its run folder** (beside the files `plan` wrote):

- `evidence.jsonl` — one JSON object per line, written only by the runner (every `{{NAME}}` value
  is written back as `{{NAME}}`). The line kinds, in order:
  - `run_start` — `ts`, `run_id`, `plan_sha256`, `playwright_version`, `data_state`, `hooks_run`,
    `plan_time_actions`, `replay_of`; exactly one, the first line.
  - `step` — `criterion`, `step` (the 0-based index), `type`, `locator`, `outcome` (`ok` or
    `failed`; `matched` or `mismatched` for an `expect`), `value` (the read value for `read`, the
    plan's own value for `fill` / `select`, else null; a `cookie:<name>` read's value is the
    cookie's fingerprint, never its value), `duration_ms`, and `error` / `stable_wait` when they
    apply; a `request` step also carries `request` — `{method, url, json_keys, status}`, the top-level
    keys of its `json` body but never the body itself; a `wait_response` step carries `response` —
    `{method, url, path, status, matched, body}`, the plan's method and URL without its query, the
    caught response's path (never its query) and status, how many responses matched by the end of
    the step, and `body` (`json`, `not_json`, `empty` or `truncated`), or `path`, `status` and `body`
    null when no reply was read (`matched` still counts the responses that came, 0 when none
    did); one per executed step (the stable wait's
    re-read is a second `read` line).
  - `criterion_end` — `criterion`, `outcome` (`completed`, `step_failed`, `stuck_screen`,
    `budget_exceeded`, `blocked`, `not_planned`), `reason`, `failed_step`, `screenshot`; one per
    criterion.
  - `run_end` — `ts`, `duration_ms`; the last line.
- `screenshots/<criterion-id>.png` — the end-state screenshot of each criterion that opened a page.
- `verdict.json` — the verdict ([`schemas/verdict.schema.json`](schemas/verdict.schema.json)):
  `schema_version`, `target`, `plan_sha256`, `playwright_version`, `plan_revision`,
  `prior_revisions` (for each earlier revision of the same criteria, ascending, the verdict of its
  own run, or null when it never ran), `replay_of`, `data_state`, `hooks_run`, `plan_time_actions`
  (when `data_state` is `unmanaged`), and per criterion `verdict`, `evidence_class`
  (`structured-read`), `read_value`, `matched`, `expected`, `reason`, `failed_step`,
  `interpretation`, `unverified_assumptions` and `steps` (each step's index, type, outcome and
  duration).
- `traces/<criterion-id>.zip` — with `--trace` only (below).

**`.selvedge/runs.jsonl` gains exactly one run line per run**: `{"event": "run", ts, run_id, entry,
counts, verdict, planner_tokens, duration_ms, plan_sha256, criteria_sha256, plan_revision,
replay_of}`. `entry` is `SELVEDGE_ENTRY` (`session` by default, or `ci` / `loomwright`);
`counts` holds the number of criteria per verdict; `verdict` is the run's overall verdict;
`planner_tokens` is the plan's own planner cost from `freeze.json` (the run itself spends none).

**`selvedge verdict <run-dir>`** turns `evidence.jsonl` and `plan.json` into `verdict.json` and
nothing else decides a verdict: `run` calls the same derivation once its evidence is closed. Per
criterion, the first match wins: no `criterion_end` line is BLOCKED `run_interrupted`; a
`not_planned` end is NOT_VERIFIABLE with its reason; any other end but `completed` is BLOCKED with
its reason; an empty judged read is NOT_VERIFIABLE `no_value_read` (even for `equals ""`); a
criterion with a `material: true` assumption is NOT_VERIFIABLE `material_assumption`, whether its
`expect` matched or not (a guessed premise decides neither PASS nor FAIL); an
`expect` that mismatched after the stable wait is FAIL, with `read_value` and `expected`; an
`expect` that held on an empty read is NOT_VERIFIABLE `no_value_read` even when a later one held
(reported on that pair); else PASS. Every
`expect` in a criterion is a check: the judged one is the first that mismatched, else the last one,
and the judged read is the read it checked, so an earlier failed check is never outweighed by a
later one that held. Re-running
`verdict` re-derives the same file and appends nothing to `runs.jsonl`. It exits 2
`evidence_missing` when there is no `evidence.jsonl` (or a line cannot be trusted), and
`plan_modified` when `plan.json` is not the plan the run executed.

**Exit precedence** for `run` and `verdict`: `1` any FAIL, else `2` any BLOCKED (or a refusal
above), else `3` any NOT_VERIFIABLE, else `0`. stdout holds one line per criterion,
`<VERDICT> [<reason>] <criterion-id>`, then `verdict <VERDICT> <path to verdict.json>`.

**`--replay <frozen-run-dir>`** runs a frozen plan again, for regression. Every check above runs
against the frozen folder first, except `already_run` (a folder that ran is the one being replayed);
the freeze-line check is that run's own line, so a folder with no freeze line (a replay folder) is
`plan_modified`: replay the folder it replayed. The replay reads `selvedge.json` from the frozen
folder's recorded `config_base`, and `--base` is checked against it (`base_mismatch`) before any
folder exists. Only then is a new run folder created, holding byte
copies of `criteria.json`, `plan.json`, `plan.sha256` and `freeze.json`, and the plan runs there
unchanged: `replay_of` (in `run_start`, `verdict.json` and the run line) is the frozen run id,
`plan_revision` is the plan's own, and `planner_tokens` is 0 (no planner-token budget applies). A
replay never repairs a plan: a renamed button the frozen locator no longer matches is BLOCKED
`step_failed` at that step. A replay that writes no evidence (a refusal, a failing hook) leaves no
new folder behind.

**`--trace`** keeps a Playwright trace of each criterion as `traces/<criterion-id>.zip`, redacted
before it is written: every `Cookie`, `Set-Cookie` and `Authorization` header value reads
`[redacted]`; every cookie value seen in any of those headers, and every `Authorization` value, is
replaced by `[redacted]` wherever it appears in the trace (a page's HTML or script included); and
every resolved `{{NAME}}` value goes back to `{{NAME}}`. With a stored sign-in session (below), the
storage state Playwright records for the context reads `[redacted]`, and every cookie and local
storage value the session holds is replaced by `[redacted]` wherever it appears, as stored and
URL-encoded; a session value shorter than 8 characters (a `"1"` flag) is left alone outside the
storage state, even where a header replays it (the header itself still reads `[redacted]`), since replacing it everywhere would mangle the trace. A `{{NAME}}` value is caught
URL-encoded too. The raw trace is
written to a private temp folder and deleted. Selvedge reads and rewrites the zip itself (Node's `zlib`, no zip tool),
and a trace it cannot redact whole (zip64, encryption, an unknown compression method, a bad
checksum, a binary entry holding a secret) is dropped, never kept: stderr says
`trace: dropped (<why>)`. Traces carry DOM snapshots but no screenshots (an image of a typed value
cannot be redacted). Honest limit: a value the page shows transformed (cut, re-cased, reversed) is
not caught. Without `--trace` nothing is traced.

## `comment`: the verdict on the PR

```
selvedge comment <run-dir> --pr <n> [--yes] [--base <ref>] [--allow-public-values]
```

Posts a run folder's verdicts to PR `<n>` as **one** comment. The comment carries a hidden marker,
`<!-- selvedge:verdict -->`; `comment` lists the PR's comments (`gh api --paginate`), takes the first
whose body holds the marker **and** whose author is the account `gh` is signed in as (`gh api user`),
updates it in place (`PATCH`), and creates one (`gh pr comment --body-file`) only when none does. The
marker is public text, so a marked comment by anyone else is never updated, and when the signed-in
login cannot be read `comment` exits 1 without posting. A comment without the marker is never touched
(it does not use `gh pr comment --edit-last`, which edits your last comment whatever it is). The body always
reaches `gh` as a file, never as command-line text. stdout is the comment URL, never the body.

**What the body shows.** A summary line (`3 PASS · 1 PASS after revision · 1 FAIL`, zero counts left
out), the short plan sha256 and revision, then one collapsed block per criterion: the criterion text,
the verdict, the planner's interpretation, its unverified assumptions (material ones marked), the
plan's steps as type and locator, the expected value (op and value from the plan), whether it
matched, the evidence class, and for BLOCKED / NOT_VERIFIABLE the reason with a hint to unblock it.
For a criterion the plan did not plan, the block also shows the planner's own `detail` (the pages
it looked at) and `rewrite` when the plan has them, redacted like a read value.

**What it never shows.** No link: a `goto` shows its URL's path only, and every URL in the criterion
text, interpretation, assumptions or expected value is cut to its path (no origin, no query string).
No `fill` or `select` value (those steps show type and locator only), no `{{NAME}}` value, no header
name (`Cookie`, `Set-Cookie`, `Authorization` read `[redacted]` wherever they appear), and nothing
from `evidence.jsonl`, screenshots or traces.

**Read values** (what each criterion's check read from the page or from a reply: a
`response_text` or `response_json:` read is a read value too) are not published unless the
**base branch's** `selvedge.json` sets `"comment": {"read_values": true}`. The base is `--base <ref>`
or, by default, `origin/<the PR's base branch>` (`gh pr view <n> --json baseRefName`); the working
tree's `selvedge.json` is never read here, so a PR cannot opt itself in. A base ref without a
readable `selvedge.json` leaves the defaults (values unpublished). With the opt-in on, `gh repo view
--json visibility` must say `PRIVATE`: a public or internal repo, or one whose visibility cannot be
read, is refused `read_values_public_repo` and nothing is posted, unless you pass
`--allow-public-values`. A published value is redacted first: an email address, a run of 6 or more
digits, a URL query string and a base64 or hex token of 32 or more characters become `[redacted]`,
then every `comment.redact` pattern is applied on top. A criterion whose plan reads a
`cookie:<name>` or a `response_set_cookie:<name>` never shows a read value, opt-in or not: a
fingerprint or a cookie's flags are not published. Honest limit: patterns cannot catch every
personal detail (a name, an address), so publish values only where every reader may see them.

**Revisions.** When the plan is a later revision of the same criteria, each criterion's verdict cell
lists its own verdict on every earlier plan, read from that revision's own run (the `runs.jsonl` run
line, never a replay) and its run folder's `verdict.json`: `FAIL on plan 1 → PASS on plan 2`. A
revision that never ran reads `not run on plan <r>`. When that run folder (it lives under the
gitignored `.selvedge/runs/`, so a fresh clone or a CI runner lacks it), its `verdict.json` or the
criterion's entry is gone, the cell shows the whole run's verdict labelled as such,
`FAIL on plan 1 (whole run) → PASS on plan 2`. The summary counts a criterion as `PASS after
revision` when it passes now and its own verdict on an earlier plan was not PASS; a whole-run
fallback never counts as one.

**Confirmation.** Without `--yes`, `comment` asks once on the terminal (`y` posts; anything else
posts nothing and exits 0); with stdin not a terminal it exits 2 `comment_requires_yes`. A run folder
with no `verdict.json` is refused `verdict_missing`, and one whose `plan.json` sha256 is not
`verdict.json`'s `plan_sha256` is refused `plan_modified`; nothing is posted. A failing `gh` exits 1.

## `/selvedge:verify`: the Claude Code adapter

```
/selvedge:verify <PR number | criteria file | pasted criteria>
```

The check, run from a Claude Code session by an agent that did not write the code: an
implementing agent checking its own work checks its own reading of the brief.

- **The command** ([`commands/verify.md`](commands/verify.md)) resolves its argument to a criteria
  command: a PR number to `selvedge criteria from-pr <n>`, an existing file to
  `selvedge criteria from-md <file>`, anything else to `selvedge criteria from-text` (the text on
  stdin). It spawns the verifier, then reads the run folder's `verdict.json` and `criteria.json`
  itself and shows one row per criterion (verdict, reason, text), the overall verdict, the plan
  sha256 and the run folder. It never writes a plan or a verdict.
- **The verifier** ([`agents/verifier.md`](agents/verifier.md)) is a subagent whose tools are
  exactly Bash and Read. It works only through the CLI, in this order: `criteria` (plus
  `criteria check`), `plan --init`, `snapshot --run-dir <the folder plan --init printed>`,
  `plan --validate` (it writes `plan.json` into the run folder with a shell heredoc, following
  [`prompts/planner.md`](prompts/planner.md)), `plan --freeze`, `run`, `verdict`. It never edits
  `plan.json` after the freeze, never reads `~/.local/state/selvedge/` (the stored sign-in
  session), never runs `comment`, `env approve`, `env hook` or `auth setup`, and never looks at the
  app except through `snapshot`. `maxTurns` bounds its run; its `token_budget` frontmatter bounds
  its prompt, which `tests/test-adapter.sh` measures as the file's bytes / 4.
- **Posting** happens only for a PR source, only after the command asks once and you answer yes,
  and only through `selvedge comment <run-dir> --pr <n> --yes`. A file or pasted-text source, any
  other answer, or a session that cannot ask (`claude -p`) posts nothing.
- **The skill** ([`skills/verify/SKILL.md`](skills/verify/SKILL.md)) is the same workflow, in the
  same command order, for any agent host that can run shell commands and read files; it is listed
  in [`skills/SKILLS_INDEX.md`](skills/SKILLS_INDEX.md).

It needs the CLI on `PATH` (`selvedge install-cli`; the command stops and says so otherwise), the
app running, and the same tools as `run`. The verdict is the CLI's: a live `/selvedge:verify`
session and a hand-run `selvedge run --replay` of its frozen plan gave the same per-criterion
`verdict.json` ([`docs/evidence/verify-adapter-equivalence.md`](docs/evidence/verify-adapter-equivalence.md)).
Honest limit: the verifier's tool list keeps it off Write and Edit, not off the shell; Bash can
still write files, so the prohibitions above are instructions, and the frozen plan's sha256 is what
makes a changed plan detectable (`plan_modified`).

## `/selvedge:setup`: the setup scout

```
/selvedge:setup [origin]
```

Works out `selvedge.json` for your app from a Claude Code session, the first time and as a checkup
later, so you do not have to learn the file to start. With no argument the origin is found from
the repo; give one (`https://staging.example.com`) for an app that does not run on this machine.

- **The command** ([`commands/setup.md`](commands/setup.md)) runs on the main thread. It spawns
  the scout, reads the open questions from the session's `proposal.json` itself, asks you each one
  (the scout never asks), records each answer with `selvedge setup answer`, shows the one summary
  `selvedge setup propose` prints, asks before writing, and only on your yes runs
  `selvedge setup apply <session> --yes`. It never decides a setting and never writes a file itself.
- **The scout** ([`agents/scout.md`](agents/scout.md)) is a subagent whose tools are exactly Bash
  and Read. It works through the [`setup` commands](#setup-commands), in this order: `setup scan`,
  a read of the repo's source for the framework, the routes and the sign-in page, `setup snapshot`
  for each page worth knowing when the app answers (so every page it opens goes through the
  browser guard under a forced `"read_only": true` config), the session's `report.json` (written
  with a shell heredoc), then `setup propose`. It returns the session folder and the open
  questions in a `SELVEDGE_SETUP_RESULT` block. It never asks you anything, never runs
  `setup answer` or `setup apply`, never reads an env file itself, never looks at the app except
  through `setup snapshot`, and never edits anything under `.selvedge/` or applies a suggestion
  or a fix. `maxTurns` bounds its run; its `token_budget` frontmatter bounds its prompt, which
  `tests/test-setup-adapter.sh` measures as the file's bytes / 4.
- **What you are asked.** Only what could not be found: a remote origin before anything is
  requested from it, the origin when no port was found, whether the data is disposable when no
  data-store host and no existing `read_only` decided it, the ready URL when the app answers but
  no health path does, the signed-in text when a sign-in page has no marker, and, always last,
  whether to write. Each question is one sentence with what was found, why it matters and the
  suggested answer first.
- **Nothing is written before your yes.** Until then the repo and its `.gitignore` are
  byte-identical; the session lives in a temp folder outside the repo. A session that cannot ask
  (`claude -p`, or no question tool) writes nothing and ends with the open questions and the line
  `setup: needs_owner (<n> questions)`.
- **Later runs** are a checkup: with a valid `selvedge.json` the summary shows only the proposed
  edits with their reasons (a health route that moved is one `ready.url` edit) and the
  suggestions from past runs; what still matches is not listed and not asked about.

It needs the CLI on `PATH` (`selvedge install-cli`; the command stops and says so otherwise) and,
to look at pages, the app running and Playwright as `snapshot` finds it. The same flow run by hand
on the sample app, with its output and timing, is in
[`docs/evidence/setup-scout.md`](docs/evidence/setup-scout.md).

**Honest limit.** The scout has a shell, and an agent with shell access can read any file you can
and could run `setup answer` itself. "Key names and hosts only" and "only the command records
answers" are instructions in the scout's prompt, plus tests of what the CLI writes
(`tests/test-setup.sh`) and of the prompt's text (`tests/test-setup-adapter.sh`); they are not a
sandbox. What does hold by construction: the scan emits no env value, `propose` redacts env-file
values from the scout's report before anything is printed or written, `setup snapshot` sends
nothing but GET, HEAD and OPTIONS, and no file in the repo changes without `apply --yes`.

## `auth` and the sign-in check

```
selvedge auth setup [--base <ref>]   run the approved hooks.auth_setup and keep the session it writes
selvedge auth setup --headed         sign in yourself in a visible guarded browser and keep that session
```

A walled page needs a signed-in browser, and an agent that types a password leaves it in its
transcript and in traces. So no model signs in: `selvedge auth setup` does it once, outside any
plan or run, and keeps the session (a Playwright storage state: cookies and local storage) where
`selvedge run` loads it.

- **`setup`** runs `hooks.auth_setup` through `selvedge env hook auth_setup`, so it needs your
  approval (`BLOCKED env_hooks_unapproved` otherwise) and every origin local
  (`BLOCKED env_hooks_remote_origin`). The hook's credentials come only from the environment
  variables `auth.env` names; one unset is `BLOCKED placeholder_unset` (stderr names it, never a
  value) and the hook does not run. The hook writes the storage state as JSON to the path in
  `SELVEDGE_STORAGE_STATE`; a hook that exits 0 without writing it, or writes something that is not a
  storage state Playwright loads (a JSON object whose `cookies` and `origins` have Playwright's
  shape and cookie rules: an `expires` of -1 or a unix time, an `http`/`https` `url`), exits 1 and
  nothing is kept. With no `hooks.auth_setup` and no `--headed` it is a usage
  error naming both.
- **`setup --headed`** needs `auth.signed_in_check`: it opens the guarded browser visibly at its
  `url` and waits (up to `SELVEDGE_AUTH_TIMEOUT_MS`, default 300000) while you sign in, until the
  locator matches, then keeps that session. No hook runs and no credential passes through selvedge.
  It needs a display, so it cannot run in CI; its tests use a stub Playwright.
- **Where the session lives:** `$HOME/.local/state/selvedge/<repo-id>/auth/storageState.json`, where
  `<repo-id>` is the sha256 of the repo's identity (the same identity approvals use). The
  directories are mode `0700` and the file `0600`, set by selvedge whatever the hook's umask. A path
  that would resolve inside the repo is never written or read.

**What `run` does with it.** Only when `selvedge.json` has an `auth` key (without one, `run` is
unchanged): every criterion's context starts from the stored session when the file exists, and the
value of every variable `auth.env` names is redacted like a `{{NAME}}` value (written back as
`{{APP_PASS}}`) in `evidence.jsonl`, `verdict.json` and stderr (and in what `selvedge snapshot`
prints, the page a planner looks at). A stored session file Playwright would not load (not JSON, or
not a storage state's shape or cookie rules) makes every criterion BLOCKED `needs_auth` before any
browser opens, with or without a sign-in check; a session Playwright itself refuses when the context
opens is `needs_auth` too, never `playwright_unavailable`. With `auth.signed_in_check` set, the
run checks the sign-in **once**, after the hooks and before the first criterion: one guarded
context with the stored session opens the check `url`, and the locator must match at least one
element within `SELVEDGE_STEP_TIMEOUT_MS`. When it does not (no session, an expired one, a redirect
to a login page):

- **nobody can sign in** — stdin is not a terminal, or `run --non-interactive` — every criterion is
  BLOCKED `needs_auth` at once, no criterion's steps run, and the run still writes its evidence,
  `verdict.json` and its `runs.jsonl` line (exit 2). There is no retry loop.
- **on a terminal** — stderr says what is needed (`selvedge auth setup --headed`; for a plan
  frozen with `--base <ref>`, `selvedge auth setup --headed --base <ref>`, so the sign-in reads the
  same `selvedge.json`), waits for one
  line (Enter), checks exactly once more, and either goes on or makes every criterion BLOCKED
  `needs_auth`. There is never a third check.

`run` never runs `auth_setup` itself. After signing in, run the plan again with
`selvedge run --replay <run-dir>` (a folder runs once). Wrappers and CI pass `--non-interactive`.
Limit: `selvedge snapshot` (what a planner looks through) does not load the session, so a planner
cannot see a walled page; its steps are written from what it can see, or by hand.

**Honest limit.** An agent with shell access can read any file you can, the session file and your
environment variables included: selvedge keeps secrets out of plans, evidence, PR comments and model
prompts, and does not claim they are out of reach. The redaction finds a value as given, in the
quoted forms Playwright prints and URL-encoded; a page that shows it cut, re-cased or otherwise transformed is not
caught. A hook that prints its own credentials prints them: its output is your command's.

## Environment variables

Read by the CLI only, never from a file in the repo:

- `SELVEDGE_PLANNER` — the planner command (`/bin/sh -c`); unset, `claude -p`.
- `SELVEDGE_PLANNER_MODEL` — the default planner's `--model` (default `sonnet`).
- `SELVEDGE_PLANNER_TOKEN_BUDGET` — a whole number of tokens, given to the planner and recorded in
  `freeze.json` (not enforced at plan time); `run` makes every criterion BLOCKED `budget_exceeded`
  when the plan's planner tokens exceed it.
- `SELVEDGE_SNAPSHOT_BUDGET` — `snapshot` calls per run folder (default 20).
- `SELVEDGE_PLAYWRIGHT_MODULE` — the Playwright entry `snapshot` and `run` load (above).
- `SELVEDGE_ENTRY` — how `run` was started, recorded in its `runs.jsonl` line: `session` (the
  default), `ci` or `loomwright`; any other value is a usage error.
- `SELVEDGE_RUN_BUDGET_MS` — the wall clock a `run` may spend, in milliseconds (default 600000),
  checked before each criterion starts: once it is spent, every criterion not yet started is
  BLOCKED `budget_exceeded` and gets no browser.
- `SELVEDGE_STEP_TIMEOUT_MS` — the time one action of a `run` may take, in milliseconds (default
  5000); a step that runs out is BLOCKED `step_failed`. The sign-in check waits as long for its
  locator.
- `SELVEDGE_AUTH_TIMEOUT_MS` — how long `auth setup --headed` waits for you to sign in, in
  milliseconds (default 300000).
- `SELVEDGE_STORAGE_STATE` — set by `auth setup` for its `auth_setup` hook: the path the hook writes
  the storage state to (selvedge then moves it into place, mode `0600`).
- `SELVEDGE_RUN_DIR` — the run folder `snapshot` records in, when `--run-dir` is not given.
- `SELVEDGE_BASE` — the config source `snapshot` reads (a ref, or empty for the working tree);
  set by `plan` for its planner, and a `--base` naming another is refused.
- `SELVEDGE_CRITERIA`, `SELVEDGE_PLAN_OUT`, `SELVEDGE_BIN`, `SELVEDGE_PLANNER_USAGE`, `SELVEDGE_PROFILE` — set by
  `plan` for the planner it runs (above), together with `SELVEDGE_RUN_DIR` and `SELVEDGE_BASE`.
  `SELVEDGE_PROFILE` is set only when `.selvedge/profile.json` is usable, and a value from your
  own environment is never passed on.

## The browser guard

The checker's browser (`lib/runner/route-guard.mjs`) runs behind two independent layers, and every
refusal names its layer:

1. **A runner-owned forward proxy** (`lib/runner/proxy.mjs`). Chromium is launched with this proxy
   and nothing else: no bypass list, no `direct://` fallback. Every connection Chromium makes goes
   through it: a navigation, each redirect hop, `fetch`, a `ws`/`wss` handshake, an https CONNECT.
   An unlisted origin is refused before any DNS lookup. A listed remote host is looked up once; if
   any address it resolves to is private, loopback, link-local, unique-local, multicast,
   unspecified or reserved (including shared CGNAT and benchmarking ranges; an IPv6 NAT64 or
   6to4 address counts by the IPv4 it embeds; local-use NAT64 and Teredo always count), it is
   refused and no connection is attempted. Otherwise the proxy connects to that validated address,
   never to the name again. If the proxy dies, the browser's requests fail (`proxy_unavailable`); they never go
   direct.
2. **A `context.route('**/*')` layer**, installed before any page exists, refuses unlisted origins
   and, without `allow_remote_mutation`, any remote request whose method is not GET, HEAD or
   OPTIONS (under `read_only`, any such request to any listed origin, local ones included:
   `read_only_mutation_refused`; the proxy applies the same rule to plain-HTTP requests). It also covers https, where the proxy cannot see the method. Service workers are
   blocked.

   **Redirects.** Chromium follows a redirect without showing the next hop to the route layer, and
   over https the proxy sees only the CONNECT, so neither would see the method of a redirect hop.
   Chromium keeps the method and body on a 307 or 308, and on a 301 or 302 for every method except
   POST (which becomes GET); a 303 turns every method except HEAD into GET. So when a remote origin
   is listed and `allow_remote_mutation` is off, the route layer sends a non-read request itself
   through the same proxy. A redirect whose next hop is a read is handed to the page and Chromium
   follows it through the proxy. For a redirect whose next hop keeps a method other than GET, HEAD
   or OPTIONS, the route layer needs the request's redirect mode, which Playwright does not show a
   route handler. So under that config an init script wraps the page's `fetch` and tags each
   non-read call with its `redirect` and `credentials` modes (a header the route layer removes
   before anything is sent):
   - **follow** (a navigation, a form, an XHR, or a `fetch` tagged `follow`): the route layer checks
     the hop's target before sending it, refuses a hop to a remote origin
     (`remote_mutation_refused`, layer `route`), and follows the rest itself, one hop at a time, as
     a browser would: `Authorization` is dropped once a hop changes origin, and cookies go only
     where the credentials mode lets them (`include`, or `same-origin` while every URL so far has
     the page's origin; a navigation, form or XHR counts as `same-origin`).
   - **manual** or **error**, or a `fetch` with no tag (one from a Worker, or a `no-cors` POST):
     the route layer never sends the hop. The page gets the redirect with its `Location` replaced by
     an unlisted `.invalid` host, so Chromium applies the page's own mode: an opaque redirect for
     `manual`, a network error for `error`, and for an untagged `fetch` that does follow, a request
     to that host, which the proxy refuses (`host_not_allowed`). Nothing reaches a real server.

   If the proxy is gone, a request the route layer sends fails `proxy_unavailable` like any other.
   The costs of the follow path: the page gets the final response under the URL it asked for, not
   the redirect target's URL; and cookies on a followed hop are the browser context's for that
   URL, without SameSite applied. (While Playwright routes the context, it answers a
   CORS preflight itself: a cross-origin `fetch` that needs one, such as a PUT or a custom header,
   sends no OPTIONS to the server, and the request goes out whatever the server would have
   allowed. `test-route-guard.sh` checks this for a request the route layer passes on and for one
   it sends itself, against a control without routing in which Chromium sends the OPTIONS.) Every request is
   still checked against the allowlist. Every other request is passed on untouched.

Playwright sends localhost through the proxy only while
`PLAYWRIGHT_DISABLE_FORCED_CHROMIUM_PROXIED_LOOPBACK` is unset, so the guard refuses to launch if
that variable is set (`proxy_loopback_disabled`).

What the guard does **not** cover:

- **The browser only.** The checker's shell, and the `env` hooks, are not behind the proxy: a
  command run from the shell can reach any host. Hooks therefore never run while any origin is
  remote.
- **HTTPS and WSS are checked by host and port only.** They are tunnelled (CONNECT), so the proxy
  never sees the path or method; there is no TLS interception. The route layer adds the method
  check for https requests the page makes, including the redirect hops that keep a non-read
  method (above).

## BLOCKED and config reasons

Every reason selvedge prints. `BLOCKED` reasons print as a stdout line `BLOCKED <reason>`; config
and usage reasons print on stderr. Both exit 2. `NOT_VERIFIABLE` reasons print as a stdout line
`NOT_VERIFIABLE <reason>` and exit 3; a plan also records them per criterion under `not_planned`,
and `verdict.json` records each criterion's reason beside its verdict.

| Reason | Kind | Meaning |
|---|---|---|
| `host_not_allowed` | BLOCKED | the browser asked for an origin not in `origins` (exact scheme, host and port) |
| `remote_resolves_private` | BLOCKED | a listed remote host resolved to a private, loopback, link-local, unique-local, multicast, unspecified or reserved address |
| `remote_mutation_refused` | BLOCKED | a method other than GET, HEAD or OPTIONS to a remote origin (directly or as a redirect hop that keeps the method: 307/308, or 301/302 for any method but POST) without `allow_remote_mutation` |
| `read_only_mutation_refused` | BLOCKED | `"read_only": true` and a method other than GET, HEAD or OPTIONS to any listed origin, localhost included (refused by both layers over plain HTTP, by the route layer over https); set `"read_only": false` only if the app's data is disposable |
| `proxy_loopback_disabled` | BLOCKED | `PLAYWRIGHT_DISABLE_FORCED_CHROMIUM_PROXIED_LOOPBACK` is set, so localhost would skip the proxy |
| `proxy_unavailable` | BLOCKED | the guard's proxy is gone; the request failed instead of going direct |
| `env_hooks_unapproved` | BLOCKED | the hooks have no approval matching their current sha256 for this repo; run `selvedge env approve` (with `--base <ref>` for a base config: the hint names the one checked) |
| `env_hooks_remote_origin` | BLOCKED | a hook was asked to run while an origin is remote |
| `env_hooks_read_only` | BLOCKED | the `seed` or `reset` hook was asked to run under `"read_only": true` (approved or not); `auth_setup` is not affected |
| `playwright_unavailable` | BLOCKED | no `playwright` module was found: neither `SELVEDGE_PLAYWRIGHT_MODULE` nor the repo's own `node_modules` |
| `placeholder_unset` | BLOCKED | a step uses `{{NAME}}` and `NAME` is not set in the environment |
| `step_failed` | BLOCKED | a plan step (or a snapshot prefix step) could not be carried out: its locator matched nothing, or the element was hidden, covered or not ready in time; the failing step's index is recorded |
| `stuck_screen` | BLOCKED | consecutive action steps left the page unchanged, so the criterion stopped before its check |
| `budget_exceeded` | BLOCKED | the run's wall-clock or planner-token budget was spent before the criterion started |
| `run_interrupted` | BLOCKED | `evidence.jsonl` has no end line for a planned criterion: the run stopped before the criterion finished |
| `needs_auth` | BLOCKED | `auth.signed_in_check` did not match (no session, or an expired one) and nobody could sign in; run `selvedge auth setup` (or `--headed`) |
| `target_not_ready` | BLOCKED | the `ready` URL did not answer its status within `timeout_s`; nothing was launched. Start the app, or fix `ready` in `selvedge.json` |
| `criterion_not_testable` | NOT_VERIFIABLE | the criterion is vague (no observable value); it is not planned and carries a rewrite |
| `criterion_plan_invalid` | NOT_VERIFIABLE | the planner's steps for this criterion broke the plan lint; `plan` set them aside under `not_planned` (the problem lines are its `detail`) and froze the other criteria |
| `side_effect_not_observable` | NOT_VERIFIABLE | the criterion names no effect a check can read, on any page the planner looked at or in any reply a `request` step or a `wait_response` can read (an email sent, a queued job no page or endpoint reports); it is not planned, and its detail names the pages and endpoints looked at |
| `exploration_budget` | NOT_VERIFIABLE | the run folder's snapshot calls are used up, so the planner could not explore further |
| `no_value_read` | NOT_VERIFIABLE | the criterion's final `read` gave an empty value (`""` or none: a `response_json:` pointer that names nothing, a body that is not JSON, a `cookie:` that is absent, a response read after a `wait_response` that caught nothing), so nothing was verified, even when the `expect` would hold |
| `material_assumption` | NOT_VERIFIABLE | the plan records an assumption marked `material: true` for the criterion, so neither a held nor a mismatched `expect` is trusted; `verdict.json` carries its text |
| `origins_empty` | config | `origins` is absent or empty; add the app you test, e.g. `http://localhost:3000` |
| `origin_invalid` | config | an origin is not exactly `scheme://host[:port]` |
| `remote_origin_without_allow_remote` | config | a non-local origin is listed without `"allow_remote": true` |
| `config_absent` | config | no `selvedge.json` at the repo root; run `selvedge env init` |
| `config_invalid_json` | config | `selvedge.json` is not valid JSON |
| `config_schema_violation` | config | an unknown key (an `auth`, `signed_in_check` or `comment` key included), an unknown hook name, a value of the wrong type (a `comment.redact` entry that is not a valid regular expression included), an `auth.signed_in_check.url` on an origin `origins` does not list, or a sign-in locator that is not one plan-step locator form (CSS or XPath) |
| `base_config_unreadable` | config | `--base <ref>` given (or `run` on a plan frozen with one), but `<ref>:selvedge.json` cannot be read |
| `base_mismatch` | usage | `run --base <ref>` (or `run --replay … --base <ref>`) names a source the frozen folder does not record as its `config_base` (it records another ref, `null`, or nothing); the recorded source always wins, so nothing is claimed or created |
| `approve_requires_tty` | usage | `env approve` was run without an interactive terminal |
| `read_values_public_repo` | usage | `comment`: the base branch's `selvedge.json` sets `comment.read_values`, but the repo is not `PRIVATE` (or its visibility cannot be read) and `--allow-public-values` was not given; nothing is posted |
| `comment_requires_yes` | usage | `comment` was run without `--yes` and stdin is not a terminal; nothing is posted |
| `verdict_missing` | usage | `comment` found no usable `verdict.json` in the run folder; run `selvedge verdict <run-dir>` first |
| `port_required` | usage | `env init` found no port (`--port`, `package.json` scripts, or a TTY prompt) |
| `already_frozen` | usage | `plan --freeze` on a run folder that already holds a frozen plan; a new plan goes in a new folder |
| `plan_invalid` | usage | `plan --validate`, a freeze (`plan`, `plan --freeze`) or a snapshot prefix found problems; each is listed on its own line, and nothing is hashed |
| `criteria_invalid` | usage | a `criteria.json` is not valid JSON or does not match its schema (an id that is not its text's hash included) |
| `criteria_not_found` | usage | no criteria were found in the input, or the `criteria.json` file is missing or empty |
| `planner_failed` | usage | the planner exited non-zero, wrote no plan, or could not be started |
| `plan_modified` | usage | the sha256 of a run folder's `plan.json` is not the one it was frozen (or run) with, or its `freeze.json` `config_base` is not its freeze line's; nothing runs and no verdict is derived |
| `already_run` | usage | the run folder already holds `evidence.jsonl`, or `run.claim` (another run of it is under way); a frozen plan runs once, a re-run goes through `--replay` |
| `not_frozen` | usage | the run folder holds no frozen plan (no `plan.sha256`, or no `plan.json` for `verdict`); freeze it with `selvedge plan --freeze` |
| `evidence_missing` | usage | `verdict` found no usable `evidence.jsonl` in the run folder: it is absent, or a line is not one of the known evidence line kinds |

## Measuring Selvedge: the known-answer set

`selvedge/eval/` holds a set of acceptance criteria whose right answers are known, used to measure
how often Selvedge says PASS when the answer is FAIL. It is an owner-only measurement tool, not part
of the CLI: nothing in `bin/` or `lib/` reads it. The set is split by underlying defect into a
tuning side and a held-out side, and the held-out answers file lives outside this repository (the
answers of held-out real-bug and non-defect cases can still be worked out from committed data;
the held-out planted variants and their answers are withheld). The set's sizes and the measured rates appear here
only in the results block below, which `node selvedge/eval/harness.mjs readme` generates from
[`eval/results.json`](eval/results.json) and `tests/test-eval-harness.sh` holds equal to it;
`node selvedge/eval/eval-set.mjs count` prints each count beside its floor. The layout, the split
rule, the outside folder, the harness and every command are in [`eval/README.md`](eval/README.md).

<!-- selvedge-eval-results:begin (generated by node selvedge/eval/harness.mjs readme; do not edit) -->

Generated from [`eval/results.json`](eval/results.json), which holds every report; the latest of each set is shown. Gate: false-PASS point estimate at most 0.05 and abstention at most 0.2 on a held-out set with a known-FAIL denominator at or above its floor.

**Held-out set — selvedge 0.12.1, planner sonnet, 2026-11-26, 235 case(s).**

Phase 3 gate: **met**.

| Rate | Numerator / denominator | Point estimate | 95% interval (Clopper-Pearson) |
|---|---|---|---|
| false-PASS (PASS on known-FAIL) | 0 / 85 | 0.0000 | 0.0000 – 0.0425 |
| false-FAIL (FAIL on known-PASS) | 3 / 150 | 0.0200 | 0.0041 – 0.0573 |
| abstention (BLOCKED + NOT_VERIFIABLE) | 25 / 235 | 0.1064 | 0.0700 – 0.1530 |

model-judged criteria, counted apart: 0. Runner flips: 0 of 235 case(s) over 1 run(s) of one frozen plan; planner flips: 0 of 235 case(s) over 1 fresh plan(s).

**Tuning set — selvedge 0.13.0, planner sonnet, 2026-12-09, 129 case(s).**

Phase 3 gate: not evaluated (the gate reads held-out reports only).

| Rate | Numerator / denominator | Point estimate | 95% interval (Clopper-Pearson) |
|---|---|---|---|
| false-PASS (PASS on known-FAIL) | 0 / 45 | 0.0000 | 0.0000 – 0.0787 |
| false-FAIL (FAIL on known-PASS) | 0 / 84 | 0.0000 | 0.0000 – 0.0430 |
| abstention (BLOCKED + NOT_VERIFIABLE) | 5 / 129 | 0.0388 | 0.0127 – 0.0881 |

model-judged criteria, counted apart: 0. Runner flips: 0 of 129 case(s) over 1 run(s) of one frozen plan; planner flips: 0 of 129 case(s) over 1 fresh plan(s).

<!-- selvedge-eval-results:end -->

## Releasing

Selvedge never uses the repository's `changelog.d/` fragments or `scripts/bump-version.sh` — those
fold into Loomwright's version only. A selvedge release changes three things together:

1. `version` in `selvedge/.claude-plugin/plugin.json`
2. the `selvedge` entry's `version` in `.claude-plugin/marketplace.json`
3. a new top heading `## <X.Y.Z> — <YYYY-MM-DD>` in `selvedge/CHANGELOG.md`

`scripts/validate-version.sh` checks 1 against 2; selvedge's own gate checks 1 against 3.

## Its own gate

```
bash selvedge/tests/run.sh
```

It checks the manifest is valid JSON with `name`, `version` and `description`, that the version
is the changelog's first release heading, and runs every `selvedge/tests/test-*.sh`. CI's `static`
job runs it. Nothing under `selvedge/` sources, runs or reads a path under `loomwright/`.

The browser tests need Node.js and download the pinned `playwright` library plus its Chromium
build into a selvedge-owned cache (`${TMPDIR:-/tmp}/selvedge-test-pw`, or
`$SELVEDGE_TEST_PW_CACHE`); that download is the only network the suite uses. Under CI a failed
download fails the gate (`playwright_install_failed`); locally the browser arms are skipped and the
rest still decide.

Which of the repository's shared gates reach this plugin, and how:
[`docs/evidence/gate-scopes.md`](docs/evidence/gate-scopes.md).
