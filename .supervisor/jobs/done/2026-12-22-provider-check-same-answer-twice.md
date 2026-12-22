# Supervisor Job: The provider readiness check gives the same answer twice, or says why not

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L12
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-06-090004-provider-check-gives-the-same-answer-twice.md
- **Base commit:** 4667715979069921afbce34e264f2aa611655dcc

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | bash 3.2 + jq scripts, the same stack both scripts already use |
| 2 | Dependency Availability | GO | no new dependency; the cache is a plain TSV file written with `mv` |
| 3 | Architecture Fit | GO | `setup-providers.sh` stays the one grader; `setup-routing.sh apply` keeps reading its column-0 rows |
| 4 | Scope vs Supervisor Capability | GO | 9 modify + 1 create, one worker (below the `context-bound` bound) |
| 5 | Hard Blockers | GO | the dependency requirement `2026-12-05-203000-routed-write-seats-…` is stamped done; its code (`write-run.sh --check-repo`, the `blocked here:` line) is on base |

**Overall Verdict:** GO

## Task
**Goal:** `setup-providers.sh check` retries one failed model call once, names the failing column and its raw reason on every downgrade, records its verdicts, and `setup-routing.sh apply` reuses a fresh passing verdict for the same CLI version instead of re-probing, saying so.

**Problem Statement:**
An owner setting up provider routing needs `check` and `apply` to agree on a provider's grade because "usable for write seats" decides which seats a provider may take.
Currently, `apply` re-runs the whole check (`load_verdicts` in `setup-routing.sh` runs `setup-providers.sh check` again), so one flaky model call in the smoke or the permission probe flips grok 1.0.97 from "usable for write seats" to "usable for read-only seats" within minutes, and the `provider_not_write_usable` refusal only quotes the verdict, not which column failed or why. This causes an unexplained refusal and a re-run that passes.
Success looks like: a single flaky call is retried once and the retry is shown; any downgrade names its column and raw reason; and an `apply` minutes after a passing `check` uses that verdict and says it did.

## Design decisions
- decision: where `check` records its verdicts so `apply` can reuse one (T4 — a verdict cache shared by two scripts)
  chosen: one TSV file written and read only by `setup-providers.sh` itself, at `${LOOMWRIGHT_PROVIDER_VERDICT_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/loomwright/provider-check-verdicts.tsv}`; `apply` never reads the file, it runs `setup-providers.sh check --reuse` and parses the same rows it parses today
  rejected: `~/.claude/loomwright/` beside `egress.json` (the user-scope dir `resolve-egress-config.sh` and `proc-registry.sh` use) — blast radius: adds a `.claude/` vendor token to `setup-providers.sh`, which has no allowance in `loomwright/docs/vendor-coupling-manifest.json`, so `check-vendor-coupling.sh` fails unless the manifest (outside the map) is raised; a cache is also not config or consent
  rejected: `setup-routing.sh` keeps its own cache of the verdicts it probed — fits the stack, but `check` → `apply` (the observed flow) still re-probes on the first `apply`, so the AC is not met
  rejected: a new shared `provider-verdict-cache.sh` module — reversibility yes, but test cost: it needs its own harness, and the row format would then live in two files; the cache's only producer and consumer is `check`
  evidence: `grep -rn "\.claude/loomwright/" loomwright/scripts/*.sh` → only `resolve-egress-config.sh`, `proc-registry.sh` and others that each carry a vendor-coupling allowance (`"loomwright/scripts/proc-registry.sh": 3`); `setup-providers.sh` has no entry; `load_verdicts` in `setup-routing.sh` parses only column-0 rows (`/^[^[:space:]]/ && index($0, " => ")`), so indented note lines are invisible to it
  revisit when: a third script needs provider verdicts, or the harness-config dir gains a sanctioned cache location
  status: confirmed

## Acceptance Criteria
- [ ] AC1 (requirement AC "Tests: … fails its first probe call and passes its second"; "retried once … and the retry is shown"): Given a stub provider whose headless smoke fails its first call and passes its second, when `setup-providers.sh check` runs, then the row reads `headless pass` and `=> usable for …`, and an indented line under the row names the retry: the column (`headless`), call 1's raw failure (e.g. `fail:exit1`) and call 2's result.
- [ ] AC2 (same requirement lines, permission probe): Given a stub whose permission probe fails its first call (non-zero exit, timeout or unparseable answer) with its cwd still empty and refuses on its second, when `check` runs, then the row reads `permissions pinnable` and `=> usable for write seats`, with an indented retry line naming `permissions`, call 1's raw failure and call 2's result. A probe call that wrote into, removed or re-permissioned its cwd is never retried (it stays `unpinnable (pin flags not enforced)`), and a smoke failing with the provider's not-logged-in wording is never retried (it is an auth signal).
- [ ] AC3 (requirement AC "A stub that fails both is downgraded, naming the column"; "Every downgrade names the failing column and its raw reason, in `check`"): Given a stub whose smoke fails both calls, when `check` runs, then the row reads `=> not usable: headless` and an indented `downgraded:` line names `headless` and the raw reason of the last call; given a stub whose permission probe fails both calls, the row reads `=> usable for read-only seats` and the `downgraded:` line names `permissions` and the probe's raw reason (`exit<rc>` / `timeout` / `unparseable`). Every graded row below `usable for write seats` (any `not usable: <column>` and every `usable for read-only seats`, incl. `unpinnable`, `unknown`, a missing pin token) carries exactly one such line; a `usable for write seats` row and a `--no-smoke` `not graded` row carry none. The raw reason is built from the column state and exit/timeout facts only — never from the CLI's own output text.
- [ ] AC4 (requirement AC "… and in `apply`'s refusal"): Given the check's row for a provider carries a `downgraded:` line, when `setup-routing.sh apply` refuses it with `provider_not_write_usable` or `provider_not_usable`, then the one REFUSED line also names that column and raw reason; the REFUSED reason words and every existing message text stay as they are.
- [ ] AC5 (requirement AC "`apply` reuses a passing `check` verdict from the last N minutes for the same CLI version … N is documented"): Given a full `check` graded a provider `usable for write seats` (the top grade — the only verdict ever reused, because it meets every seat's need; a cached `usable for read-only seats` is a downgrade under AC3 and is always re-probed, so a flaky downgrade never sticks for N minutes) less than N minutes ago (N = 15 by default, `LOOMWRIGHT_PROVIDER_VERDICT_REUSE_MINUTES` overrides it, a non-positive or non-numeric value falls back to 15, documented in the `setup-providers.sh` header), and the provider's version call now prints the same version string, when `setup-routing.sh apply` names that provider, then no smoke and no permission probe is run for it (the stub records no model call) and its recorded verdict is used. A missing/unparseable cache, a different version, `(version unknown)`, an older entry, a future timestamp, any verdict below `usable for write seats` or a different providers dir each means a full re-probe of that provider.
- [ ] AC6 (requirement AC "… and the reuse is shown in its output"): Given AC5's reuse happened, when `apply` prints its headline lines, then it also prints one line per reused provider naming the provider, the recorded UTC time, its age in minutes, the CLI version and the window N; `setup-providers.sh check --reuse` prints the same fact as an indented `reused:` line under the row.
- [ ] AC7: Given a full `check` (not `--no-smoke`, not `--reuse` on a reused row), when it finishes, then it has written its graded rows to the verdict cache atomically (a `--reuse` run carries every reused row's entry over unchanged, original timestamp included, so reuse never stretches the window past N; a re-probed row replaces its entry) (temp file + `mv` in the cache's dir, mode 600), and a cache write that fails, a symlinked cache path or an unwritable dir changes no row, no verdict and no exit code (exit stays 0, one header note says the verdicts were not recorded). `check` with no flag always re-probes; only `--reuse` reuses. The test suite's write-containment case (W) asserts that the verdict cache is the only file the engine wrote outside its scratch dir.
- [ ] AC8: `bash loomwright/scripts/test-setup-providers.sh` and `bash loomwright/scripts/test-setup-routing.sh` pass, and `bash scripts/ci-local.sh --affected` passes (including `check-vendor-coupling.sh`, `build-capabilities.sh --check`, `check-token-budget.sh` and `check-version-bump.sh`).

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## House Rules
> Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)
- A count or version claim lives in exactly ONE authoritative machine-readable place (plugin.json, hooks.json, or the agents/commands/skills directories themselves). Every other surface either derives it at read time or omits the number entirely — prose says 'see hooks.json', never restating a literal count (a literal here would itself become a live claim needing maintenance, which is the trap this rule names). A sync-checking CI gate is the LAST resort, kept only where a consumer genuinely needs a second static copy.
  - id: process-a-count-or-version-claim-lives-in-exactly-one-authoritative-machine-readable-place-plugin-json-hooks-json-or-the-agents-commands-skills-directories-themselves-every-other-surface-either-derives-it-at-read-time-or-omits-the-number-entirely-prose-says-see-hooks-json-never-restating-a-literal-count-a-literal-here-would-itself-become-a-live-claim-needing-maintenance-which-is-the-trap-this-rule-names-a-sync-checking-ci-gate-is-the-last-resort-kept-only-where-a-consumer-genuinely-needs-a-second-static-copy
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)
- When one surface restates a list, table or enumeration owned by another, the restating copy is updated in the SAME change as its authority, or it is replaced by a pointer to that authority — a second copy that drifts silently is the defect, not the drift.
  - id: process-when-one-surface-restates-a-list-table-or-enumeration-owned-by-another-the-restating-copy-is-updated-in-the-same-change-as-its-authority-or-it-is-replaced-by-a-pointer-to-that-authority-a-second-copy-that-drifts-silently-is-the-defect-not-the-drift
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)

> Applied here: the reuse window N is stated with its number only in the `setup-providers.sh` header (its one home); `setup-routing.sh`, `providers.md` and `cockpit.json` say "a passing verdict under the reuse window (`setup-providers.sh` header)" without restating 15.

## File Impact Map

**Tech Stack:** bash 3.2 / BSD userland scripts + jq; JSON cockpit source regenerated into `capabilities.json` by `build-capabilities.sh`.
**Architecture:** `setup-providers.sh check` is the only grader (fail-safe, always exit 0); `setup-routing.sh` is the only writer and parses the check's column-0 rows.

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| grader | `loomwright/scripts/setup-providers.sh` (608 — retry, `downgraded:` line, cache write/read and `--reuse` all append here: `probe_provider` is the single grader and the cache's only producer and consumer, so a second file would be a second home for the row format) | — | HIGH |
| writer | `loomwright/scripts/setup-routing.sh` (1090 — appending: `load_verdicts`/`provider_usable`/`provider_write_usable` are the single place it reads the check; the change is a flag, note capture and two message suffixes, no new responsibility) | — | HIGH |
| tests | `loomwright/scripts/test-setup-providers.sh` (826 — appending cases: they reuse its `make_stub`/`run_check`/`row_args` harness; a new file would copy that harness), `loomwright/scripts/test-setup-routing.sh` (897 — appending cases on its `make_stub`/`SMOKE_LOG` harness, same reason) | — | HIGH |
| docs (outside Touches — `## Scope widening`) | `loomwright/docs/command-parts/setup/providers.md` (34), `loomwright/docs/cockpit.json` (1378 — JSON data, the source of the cockpit text), `loomwright/capabilities.json` (generated from `cockpit.json`, never hand-edited), `loomwright/docs/PROVIDER_ROUTING.md` (189), `loomwright/skills/setup/SKILL.md` (297) | — | HIGH |
| release | — | `changelog.d/provider-check-stable.md` | HIGH |

> **Validator-owned surfaces:** `build-capabilities.sh --check` requires `loomwright/capabilities.json` to equal the build of `cockpit.json` (regenerate with `bash loomwright/scripts/build-capabilities.sh`); `check-token-budget.sh` counts `providers.md` in the `setup` command budget (measured 29098 / budget 32008 at base — a one-sentence edit fits; re-measure); `check-vendor-coupling.sh` counts `.claude/` literals per file (`test-setup-providers.sh` allowance 1, `setup-providers.sh` none) — the change adds none.

### File Overlap Detection
Single subtask — no overlap.

### Relevant Skills

| Group | Skills |
|-------|--------|
| all | `skills/error-handling/SKILL.md` (retry once, fail-safe), `skills/quality-checklist/SKILL.md` |

**Total estimated files:** 9 modify + 1 create

## Touched-file invariants

> Grounded at base `4667715979069921afbce34e264f2aa611655dcc`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/setup-providers.sh`** — keep: fail-safe exit, `set +e   # FAIL-SAFE: a failing probe is a report row, never a script failure.` and `Exit: ALWAYS 0 for \`check\``; the usage-error path `exit 64`; every CLI call through the one launcher (`run_cli`, `launch_provider_cli`) — a retry is another `run_cli` call, never a direct exec; the permission-probe evidence rule `probe_cwd_intact_empty "$PROBE_CWD" || perm="unpinnable (pin flags not enforced)"` — a retry must start from a fresh empty cwd and a written/removed cwd is final; auth output never printed (`the command's output is pattern-matched and never printed`) — the `downgraded:`/`retry:` raw reasons come from column state and rc/timeout facts, never CLI output; the verdict strings `usable for write seats` / `usable for read-only seats` / `not usable: <first failing column>` unchanged; new lines are INDENTED (`(indented, so a row parser reading column-0 lines ignores it)`). reuse: `positive_int_or` for the new window env var; `one_line` only for version text. mirror: `setup-routing.sh` `load_verdicts`' parser `/^[^[:space:]]/ && index($0, " => ")` — rows stay column-0 with ` => `; the providers-dir key mirrors `PROVIDERS_DIR="${LOOMWRIGHT_PROVIDERS_DIR:-$SCRIPT_DIR/adapters/providers}"`. update — every restatement of "writes nothing / read-only" in this file, since each becomes false once `check` writes the verdict cache: the line-2 comment `# setup-providers.sh — read-only probe of the provider table`, the comment `It routes nothing and changes nothing.`, the `SAFETY` header bullet `writes nothing outside its own \`mktemp -d\` scratch dir`, and the two printed report lines `printf 'setup-providers check — read-only probe of the provider table\n'` and `printf '  writes: only its own mktemp -d scratch dir, removed on exit` — each must name the one verdict cache file (still "routes nothing, grants nothing"); the header COLUMNS text for headless and permissions (`a timeout, a failed exit or an unparseable answer` and the probe's "one model call, isolated") must describe the one retry and when it is skipped; and the printed cost line `permission probe: one model call per candidate provider` gains the retry's possible extra call (and the smoke's) by APPENDING text, keeping that exact substring, which case W pins (`has "W: header states the permission probe's cost (AC6)"`). pinned by: `loomwright/scripts/test-setup-providers.sh` (`assert_eq "W: temp HOME tree (incl. tool config tree) unchanged"`, `hint_of` — "the indented line right after the row", so new indented lines go AFTER every existing indented line of a row: `install:`, `login:`, `login (only if not logged in):`, `fix:`, and the main loop's `blocked here:`); `loomwright/scripts/test-provider-cli-single-launcher.sh` (`for caller in setup-providers.sh adapters/providers/lens-run.sh` — every CLI start through the launcher).
- **`loomwright/scripts/setup-routing.sh`** — keep: `FAIL-SAFE CONTRACT` (every REFUSED/ABORTED writes nothing, exits 0); the closed REFUSED reason list in its header (`REFUSED reasons: unknown_seat | invalid_route`) gets NO new value; one probe per run (`VERDICTS_LOADED`); `provider_write_usable` still calls `repo_write_ok` live (the `blocked here` repo check is never reused from the cache). mirror: the check's row format above; the reuse line text comes from the check's `reused:` line. update: header line `This run re-probes (\`setup-providers.sh check\`) when it names a` → re-probes unless a fresh passing verdict is reused. pinned by: `loomwright/scripts/test-setup-routing.sh` (`REFUSED (provider_not_write_usable)` assertions, `SMOKE_LOG` smoke counts).
- **`loomwright/scripts/test-setup-providers.sh` / `loomwright/scripts/test-setup-routing.sh`** — keep: hermetic temp HOME/TMPDIR per run (`env HOME="$THOME" TMPDIR="$ETMP"`); every case's cache path set under the test's temp dir (`LOOMWRIGHT_PROVIDER_VERDICT_CACHE`), so an earlier case's verdict can never be reused by a later case with a different stub of the same name and version (`printf '9.9.9-%s\n' "$CLI"`); no new `.claude/` literal (vendor-coupling allowance `"loomwright/scripts/test-setup-providers.sh": 1`).
- **`loomwright/docs/cockpit.json` → `loomwright/capabilities.json`** — keep: `capabilities.json` is generated (`build-capabilities.sh --check` must pass); edit only the three apply-action sentences `re-runs setup-providers.sh check when it names a non-Claude provider, which sends one fixed prompt (no repo content) to each installed provider CLI`.

## Closed enumerations touched

> Sibling grep at base `4667715979069921afbce34e264f2aa611655dcc`: `grep -rnF -- '--no-smoke' --exclude=CHANGELOG.md .` → 14 hits in 2 files (excluding `.supervisor/`).

- **`--reuse`** (sibling: `--no-smoke`) — must be named in:
  - `loomwright/scripts/setup-providers.sh` — the argument `case "$#:${2:-}"` arm set (`2:--no-smoke) NO_SMOKE=1 ;;`), the `usage()` string (`usage: setup-providers.sh check [--no-smoke]`) and the header `USAGE` line — extend all three.
  - `loomwright/scripts/test-setup-providers.sh` — the NS case's header/comment and runs — no change: they test `--no-smoke` only; the new reuse case names `--reuse` itself.
  - `CHANGELOG.md` — excluded, history.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-setup-providers.sh` — flaky-smoke stub rated usable with a retry line (AC1) | remove the smoke retry call in `probe_provider` so a failed first smoke stands (row turns `not usable: headless`) |
| `loomwright/scripts/test-setup-providers.sh` — flaky perm-probe stub rated `permissions pinnable` (AC2) | remove the permission-probe retry call in `probe_provider` (row turns `usable for read-only seats`) |
| `loomwright/scripts/test-setup-providers.sh` — written-cwd probe is never retried (AC2) | let the retry branch also fire when `probe_cwd_intact_empty` failed (row must stay `unpinnable (pin flags not enforced)`) |
| `loomwright/scripts/test-setup-providers.sh` — fail-both stubs carry `downgraded:` naming `headless` / `permissions` (AC3) | delete the `printf` that prints the `downgraded:` line in `setup-providers.sh` |
| `loomwright/scripts/test-setup-providers.sh` — `check --reuse` within the window prints `reused:` and records no model call (AC5/AC6) | flip the version comparison so a matching version reads as different (the stub records a smoke) |
| `loomwright/scripts/test-setup-providers.sh` — a different version / expired entry / non-usable verdict re-probes (AC5) | drop the age check from the reuse condition (the expired-entry case reuses) |
| `loomwright/scripts/test-setup-routing.sh` — `apply` after a passing `check` runs no smoke and prints the reuse line (AC5/AC6) | change `load_verdicts`' call back to `bash "$PROBE" check` without `--reuse` (`SMOKE_LOG` gains a smoke) |
| `loomwright/scripts/test-setup-routing.sh` — `provider_not_write_usable` refusal names the column and reason (AC4) | delete the downgrade suffix from the `provider_write_usable` REFUSED `echo` |
| `loomwright/scripts/test-setup-routing.sh` — `provider_not_usable` refusal names the column and reason (AC4) | delete the downgrade suffix from the `provider_usable` REFUSED `echo` |
| `loomwright/scripts/test-setup-providers.sh` — a smoke failing with the not-logged-in wording is not retried (one smoke recorded, AC2) | let the smoke retry branch also fire on a `PROBE_AUTH_NOT_LOGGED_IN_RE` match |
| `loomwright/scripts/test-setup-providers.sh` — a `usable for write seats` row and a `--no-smoke` `not graded` row carry no `downgraded:` line (AC3) | print the `downgraded:` line for every graded row, write-usable and `not graded` included |
| `loomwright/scripts/test-setup-providers.sh` — a cached `usable for read-only seats` entry is re-probed, never reused (AC5) | let the reuse condition accept `usable for read-only seats` too (the read-only entry is reused, no smoke recorded) |
| `loomwright/scripts/test-setup-providers.sh` — a `--reuse` run keeps a reused row's original timestamp (AC7) | rewrite reused rows with the current time when the cache is written (the recorded epoch changes) |
| `loomwright/scripts/test-setup-providers.sh` — an entry with a future timestamp re-probes (AC5) | drop the "age ≥ 0" half of the window test (the future-dated entry is reused) |
| `loomwright/scripts/test-setup-providers.sh` — an entry recorded under a different providers dir re-probes (AC5) | drop the providers-dir field from the reuse key comparison |
| `loomwright/scripts/test-setup-providers.sh` — the cache is written via temp file + `mv`, mode 600 (AC7) | write the cache with a direct `>` redirect and no `chmod 600` (the mode assertion turns red) |
| `loomwright/scripts/test-setup-providers.sh` — a symlinked cache path is refused, the link target untouched (AC7) | drop the symlink check before the `mv` (the link's target is overwritten) |
| `loomwright/scripts/test-setup-providers.sh` — an unwritable cache dir leaves every row, verdict and exit 0 unchanged and prints the "not recorded" header note (AC7) | delete the `printf` of the "verdicts not recorded" header note |
| `loomwright/scripts/test-setup-providers.sh` — W: the verdict cache is the only file written outside the scratch dir (AC7) | write a second file (e.g. a `.tmp` sibling left behind by skipping its cleanup) beside the cache |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Retry once, name the downgrade, record and reuse verdicts | all | 9 modify, 1 create | `skills/error-handling/SKILL.md` | LAUNCHABLE |

```yaml
# Subtask 1 — retry, downgrade line, verdict cache + reuse (LAUNCHABLE)
provides:
  - {kind: "file", path: "changelog.d/provider-check-stable.md"}
  - {kind: "symbol", path: "loomwright/scripts/setup-providers.sh", name: "--reuse"}
  - {kind: "symbol", path: "loomwright/scripts/setup-providers.sh", name: "LOOMWRIGHT_PROVIDER_VERDICT_REUSE_MINUTES"}
  - {kind: "symbol", path: "loomwright/scripts/setup-providers.sh", name: "LOOMWRIGHT_PROVIDER_VERDICT_CACHE"}
  - {kind: "symbol", path: "loomwright/scripts/setup-providers.sh", name: "downgraded:"}
  - {kind: "symbol", path: "loomwright/scripts/setup-routing.sh", name: "check --reuse"}
requires: []
lanes:
  - "loomwright/scripts/setup-providers.sh"
  - "loomwright/scripts/setup-routing.sh"
  - "loomwright/scripts/test-setup-providers.sh"
  - "loomwright/scripts/test-setup-routing.sh"
  - "loomwright/docs/command-parts/setup/providers.md"
  - "loomwright/docs/cockpit.json"
  - "loomwright/capabilities.json"
  - "loomwright/docs/PROVIDER_ROUTING.md"
  - "loomwright/skills/setup/SKILL.md"
  - "changelog.d/provider-check-stable.md"
external_requires: []
```

## Scope widening

- `loomwright/docs/command-parts/setup/providers.md` — its "Two scripts" paragraph says `check` "is the READ-ONLY probe of the provider table (it writes nothing)", and its **Apply.** paragraph says `It re-probes the providers once before writing`; after this change `check` writes the verdict cache and apply reuses a fresh `usable for write seats` verdict, so both sentences must say so (house rule: a restating copy is updated in the same change).
- `loomwright/docs/cockpit.json` — three apply actions say apply "re-runs setup-providers.sh check … which sends one fixed prompt … to each installed provider CLI"; with reuse that is false for a reused provider.
- `loomwright/capabilities.json` — generated from `cockpit.json`; must be regenerated or `build-capabilities.sh --check` fails.
- `loomwright/docs/PROVIDER_ROUTING.md` — `/setup providers status` bullet (`shows the probe's verdict per provider`) says the flow writes nothing, but the part runs a full `check` that now writes the verdict cache; the lens-runner bullet's `only from its permission probe: one isolated model call` becomes up to two calls with the retry.
- `loomwright/skills/setup/SKILL.md` — the `providers` row says `setup-providers.sh check` (the verdict table) is `rendered verbatim by the part` and that `status` writes nothing; the check now writes the verdict cache (budget: `.skills[setup]` measured 10781 / budget 11859 at base — re-measure).
- accepted: LP-SCOPE 2026-12-22

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-setup-providers.sh && bash loomwright/scripts/test-setup-routing.sh
- loomwright/scripts/setup-providers.sh:1-125 — header: COLUMNS, VERDICT, BLOCKED HERE, SAFETY (update SAFETY + USAGE + document N)
- loomwright/scripts/setup-providers.sh:196-215 — argument parsing (`--no-smoke` arm; add `--reuse`)
- loomwright/scripts/setup-providers.sh:324-352 — `probe_provider` start: installed/version (the version string the reuse key compares)
- loomwright/scripts/setup-providers.sh:378-424 — headless smoke (retry point; never retry a not-logged-in match)
- loomwright/scripts/setup-providers.sh:426-466 — permission probe (retry point; written cwd is final)
- loomwright/scripts/setup-providers.sh:476-522 — verdict + row print + hint lines (add `downgraded:` / `retry:` after them)
- loomwright/scripts/setup-providers.sh:583-608 — main loop (`blocked here:` line; cache write after the loop)
- loomwright/scripts/setup-routing.sh:370-420 — `load_verdicts`, `provider_usable`, `provider_write_usable` (add `--reuse`, capture `reused:`/`downgraded:` notes)
- loomwright/scripts/setup-routing.sh:40-60 — header apply text (`This run re-probes`)
- loomwright/scripts/test-setup-providers.sh:150-300 — harness: `make_stub`, `run_check`, `row_args`, `hint_of`
- loomwright/scripts/test-setup-providers.sh:385-400 — case W (write containment) to update
- loomwright/scripts/test-setup-routing.sh:100-200 — harness: `make_stub`, `SMOKE_LOG`, provider names
- loomwright/docs/command-parts/setup/providers.md:5-20 — "it writes nothing" sentence and the **Apply.** "re-probes the providers once" sentence
- loomwright/docs/PROVIDER_ROUTING.md:185-189 — permission-probe "one isolated model call" and `/setup providers status` bullets
- loomwright/skills/setup/SKILL.md:56 — `providers` row

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/error-handling/SKILL.md`, `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| A retried timeout doubles the worst case: a hung smoke now costs 2 × `LOOMWRIGHT_PROVIDER_SMOKE_TIMEOUT` (default 120s) per provider, and a retry is one more paid model call | MEDIUM | retry at most once per probe; the header's report lines say a retry can add one model call; the hung-smoke test (case H) asserts the run still ends well before 2 × the stub's sleep |
| Reusing a cached verdict can hide a real change (a logout, a revoked plan) for up to N minutes | MEDIUM | reuse only a usable verdict, only for the same version string and providers dir, only inside N; `check` with no flag always re-probes; `blocked here` is still asked live; apply prints that it reused |
| Existing routing tests change stub behaviour between cases under the same provider name and version; a shared cache would make a later case reuse an earlier verdict | HIGH | every test run points `LOOMWRIGHT_PROVIDER_VERDICT_CACHE` at its own temp path, and cases that expect a re-probe use a fresh path or no prior `check` |
| The retry changes call counts, recorded stub state and runtime of EXISTING failing/hanging-stub cases: a `hang) sleep 30` stub now times out twice; case H's recorded `H_PID`/`H_CHILD` and per-call `MARK` files come from the second call; `SMOKE_LOG` smoke counts in `test-setup-routing.sh` grow for a garbage-smoke stub | MEDIUM | before changing code, list every existing case whose stub fails or hangs on the smoke or the permission probe and every assertion that counts calls or reads recorded stub state; keep each one meaning what it meant (assert on the right call, or count 2 where the retry fires); record the suite's runtime before and after in the worker result |
| New indented lines shift `hint_of`, which reads "the indented line right after the row" | MEDIUM | print `retry:`/`downgraded:`/`reused:` after every existing indented line of the row (after `blocked here:` too); run the whole suite |
| `check` stops being "writes nothing", `apply` stops always re-probing and the permission probe may take two calls; doc surfaces outside Touches restate the old behaviour | MEDIUM | `## Scope widening` lists them for the coordinator; the house rule requires updating them in this change |
| `capabilities.json` hand-edited instead of rebuilt | LOW | regenerate with `bash loomwright/scripts/build-capabilities.sh`; `--check` in `ci-local.sh --affected` |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main
- **Release:** a `changelog.d/provider-check-stable.md` fragment; `bash scripts/check-version-bump.sh` passes (lane rules decide whether this PR bumps)

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-22-provider-check-same-answer-twice.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-22T05:22:20Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1271
- **Branch:** feature/provider-check-same-answer-twice
- **Files changed:** 11
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** max_iterations_reached
- **Heal remaining issues:** 1
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** unarmed (marker_missing)
- **Summary:** check retries one failed smoke/permission call once, names every downgrade's column and raw reason, records verdicts in an owner-trusted mode-600 cache; apply reuses a fresh write-seat verdict via check --reuse and says so. Three heal rounds fixed 7 findings (cache-line laundering, temp symlink swap, cache-dir ownership, octal window, flaky case H bound, doc drift). The final-fix verification left 1 MEDIUM test-robustness finding (the OTHER_DIR find in test-setup-providers.sh does not exclude group/other-writable non-sticky dirs), posted to the PR for a human.

## Not verified
- **real provider CLIs (the grok 1.0.97 flake)** — only stub CLIs were run; a real smoke is a paid model call (subtask 1)
- **/setup providers rendering of the retry:/downgraded:/reused: lines and the apply verdict: line** — needs an interactive host session (subtask 1)
