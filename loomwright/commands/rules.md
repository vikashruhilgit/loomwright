---
description: Maintain the committed .agent/rules/ house-rules substrate — list / suggest / add / retract / check / audit project conventions an implementer can read on the DO side, not only get caught on the REVIEW side. Advisory enforcement is wired (never-gating) at the worker / Phase 4.5 / Code Reviewer / SessionStart-nudge seams; `add` (with optional `--supersedes` and repeatable `--applies-to` path routing) and `retract` are both mechanized in add-rule.sh, `check` in rules-check.sh (unattended `check` execution gated via --no-cmd), and `audit` in audit-rules.sh (read-only, re-validates the standing store over time).
effect: local-write
needs: [git, jq]
exclusive: false
subcommands: [list, suggest, add, retract, check, audit]
flags: [--supersedes, --applies-to, --enforcement, --check]
effect_by: {list: read, audit: read}
---

> **Reads code read-only on `list` / `suggest` / `audit` / `check`; the write paths are `add` (append-only) and `retract` (curation/anti-rot, remove-only) — both write a single path-contained `*.json` under `.agent/rules/` on explicit confirmation, and both go through the sole-writer `add-rule.sh`.** `.agent/rules/` is the plugin's first **committed-convention** surface — version-controlled, travels with the repo (unlike the gitignored `.supervisor/` / `.claude/agent-memory/`). The protocol authority for every flow is `${CLAUDE_PLUGIN_ROOT}/skills/rules/SKILL.md` — read it at Step 0; when this command and that skill disagree, **the skill wins**.

# Command: /rules

> **The committed house-rules substrate.** `/rules` maintains a single, version-controlled source of truth for project conventions (`.agent/rules/*.json`) so an implementer can read them while doing the work, not only get caught on review. The substrate (store, schema, fail-safe reader `read-rules.sh`, this authoring command) shipped in slice #3b-i; **slice #3b-ii added ADVISORY enforcement** — the reader is consumed (never-gating, subordinate to CLAUDE.md) at the worker / Phase 4.5 self-heal / Code Reviewer / SessionStart-nudge seams (the one gate, added by automate-followups/07, is outside the reader: a stamped, gate-countable `must` check that FAILS — see `check` below), and at plan time by Launch Pad (`read-rules.sh --with-ids`, feeding Plan Reviewer Criterion 17 — `skills/rules/SKILL.md` §5); `/rules add` is mechanized into the sole-writer `add-rule.sh`; and `/rules check` is mechanized into `rules-check.sh` with a default-off `--no-cmd` unattended trust valve. The reader still surfaces each `check` as DATA and **never executes it**. **Curation/anti-rot** added a `supersedes` field (optional flag on `add`) and a `retract` action — both mechanized in `add-rule.sh`; see Subcommands below.

## Purpose

Conventions a team agrees on tend to live in heads, in CLAUDE.md prose, or get re-discovered every review round. `.agent/rules/` makes them **first-class, committed data**: zero-or-more `*.json` files, each a JSON array of rule objects (`id` · `category` · `statement` · `enforcement` (`advisory` | `must`) · `check` · `provenance` · optional `applies_to` path routing · optional `supersedes`). `/rules` is how you read, propose, author, retract, and (human-invoked) verify them. The rules are **subordinate to CLAUDE.md** — on conflict, CLAUDE.md wins.

## Usage

```bash
/rules list                 # show all valid rules (advisory reader output; repo-wide — no path args)
/rules suggest              # scan the repo → PROPOSE rules for human review (never auto-writes)
/rules add                  # append one rule to .agent/rules/<category>.json (confirm-only)
/rules add --supersedes X   # append a rule that supersedes (hides) an OLDER rule id X
/rules add --applies-to G   # append a rule scoped to path-glob G (repeatable; omit ⇒ repo-wide)
/rules add --enforcement must --check C   # PROVE C first (prove-rule-check.sh), then add with --proof
/rules retract              # remove an existing rule object by id (confirm-only)
/rules check                # human-invoked: run `must` rules' checks after explicit confirmation
/rules audit                # read-only: re-validate the standing rules store, propose fixes
```

## Subcommands

The protocol for each is defined in `skills/rules/SKILL.md` (§ numbers below); this restates the load-bearing contracts so the command is self-explanatory.

**Final report and questions:** Read `${CLAUDE_PLUGIN_ROOT}/skills/plain-language/SKILL.md` before writing the final report or asking the owner a question, and follow it (plain summary first, technical items under `Details`); the reader's advisory output stays verbatim, and rule fields and the output of `add-rule.sh`, `rules-check.sh` and `audit-rules.sh` stay exactly as they are.

### `list` (§4, §5 — read-only)

Invoke the fail-safe reader and show its advisory output verbatim:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/read-rules.sh"
```

The reader merges `.agent/rules/*.json` in `LC_ALL=C` path-sorted, first-seen-`id`-wins order, fail-safe-skips any invalid object (missing field / unknown `enforcement` / duplicate `id`), and emits an advisory markdown block headed `## Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)` listing each rule's `statement`, `category`, a `must` flag for `must` rules, and its `check` **shown as DATA only — text, never executed by the reader.** It emits NOTHING and exits 0 when no valid rule exists (so machine consumers can gate on non-empty stdout).

**Path routing (`applies_to`) — the positional args are a real filter.** Pass touched paths as positional args to scope the output:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/read-rules.sh" loomwright/scripts/read-rules.sh docs/x.md
```

A rule with `applies_to: null` (or no such key) is **repo-wide** and always emitted. A rule with a non-empty array of globs is emitted only when one of the supplied paths matches one of its patterns. **Everything ambiguous fails OPEN** — a malformed `applies_to` (non-array, non-string element, empty array) emits the rule repo-wide with a diagnostic to stderr + `.supervisor/logs/memory.log`, and so does a call with **no args at all** (`/rules list`'s own shape, and the SessionStart nudge's). Supersession is resolved **before** routing, so a rule routed out of one call never resurrects the rule it supersedes. The patterns are bash `case` globs, **not** `.gitignore` patterns (`*` and `**` are equivalent and both cross `/`) — see `skills/rules/SKILL.md` §1 for the full syntax table and §3 for the routing contract.

### `suggest` (§6 — scan-to-suggest, propose-only)

Analyze the repo and **PROPOSE** rules — never blank-slate-ask, never auto-write:

- **Scanner (degrades gracefully, never blocks):** always grep / glob / read of the repo, plus `claude-md-validation` convention patterns.
- **Output:** a list of proposed rule objects (suggested `category` / `statement` / `enforcement` / `check`), surfaced for human review.
- **Human-confirmed:** nothing is written without explicit user confirmation. On confirm, each accepted proposal is routed through the `add` write discipline below.
- **Never blocks** and never auto-applies.

### `add` (§7 — append-only write discipline, confirm-only)

`add` is a **thin caller** of the sole-writer helper `scripts/add-rule.sh` (invoked as shown below) — it does **not** re-implement the write in prose. The helper enforces the §7 write discipline **in code** (path containment + value validation + array-only parse-gate + atomic append), so the command just collects the fields and delegates:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/add-rule.sh" \
  --category "<category>" \
  --statement "<statement>" \
  --enforcement "<advisory|must>" \   # optional, default advisory
  --check "<shell string>" \          # optional, default null (omit for a null check)
  --proof "<proof-file>" \            # REQUIRED with --enforcement must + --check, refused otherwise — see "Proof step" below
  --source "<who/what added it>" \    # optional, default "/rules add"
  --supersedes "<older-rule-id>" \    # optional (curation/anti-rot) — see below
  --applies-to "<path-glob>" \        # optional, REPEATABLE — path routing scope; omit for repo-wide
  --confirm                           # write only when passed (see confirm-only)
```

The helper, per `add-rule.sh` (mechanizing SKILL.md §7):

1. **Category containment (in code).** Slugs a **legitimate** `category` to a single `[a-z0-9-]` path segment via benign normalization only, and **REJECTS** (aborts, non-zero, with a diagnostic — never silently sanitizes) any `category` containing `/`, `..`, a leading dot, shell metacharacters, or that is empty / empty-after-slug. The write can **NEVER escape `.agent/rules/`**.
2. **Value validation before writing** (so it never authors a rule `read-rules.sh` would skip): non-empty `statement` + non-empty derived `statement-slug`; `enforcement` exactly `advisory`|`must`; `check` a string or null; `--supersedes` (when given) non-empty, newline-free, and rejected as a self-reference against the about-to-be-created id.
3. **Array-only parse-gate** the target `.agent/rules/<category-slug>.json` with `jq -e 'type=="array"'` — **ABORT, never clobber** a malformed or valid-but-non-array pre-existing file; create as a single-element array if absent.
4. **Deterministic unique `id`** = `<category-slug>-<statement-slug>`, suffixed `-N` (`-2`, `-3`, …) on collision across the **merged set** (matching the reader's global dedup scope).
5. **Stamps** `provenance.source` (from `--source`) + `provenance.added` (UTC ISO-8601), builds the object with `jq -n --arg …` (never string-interpolating untrusted input), writes via **temp-file + atomic `mv`**, then **read-back verifies** the file parses and contains the new id.
6. **Confirm-only:** writes ONLY when `--confirm` is passed (or an interactive TTY confirms). With no `--confirm` and non-interactive, it **prints the planned write and writes nothing**. Append-only — never edits or removes an existing rule via the ADD action (`--retract`, below, is the one sanctioned exception).

The path-containment and validation guarantees are proven by `scripts/test-add-rule.sh` (rejects `../escape`, `a/b`, `.hidden`, `foo;rm -rf`, backtick, and empty categories; asserts no traversal write).

**Proof step — `--enforcement must` with `--check` (verified rule checks, owner decisions D1–D4).** A check that passes today proves nothing on its own (`true`, an always-present token, a path typo), yet a stamped, gate-countable `must` check counts at Phase 4.5, the drain and `gate-eval` condition 7. So before calling `add-rule.sh`, `/rules add` proves the check can tell right from wrong, in this order:

1. Get a **counterexample**: a unified-diff patch introducing ONE violation of the rule (D1) — the human author supplies it (it is never generated). Put the patch, and the proof file below, under `mktemp -d` — **outside the repo**.
2. Run the prover, which **DISPLAYS the check and the patch** and runs only on `--confirm` (pass it only after the human has seen both and said yes) or an interactive TTY `y` — an environment variable never confirms:

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/prove-rule-check.sh" \
     --check "<shell string>" --counterexample "<dir>/counterexample.patch" \
     --out "<dir>/proof.json" --confirm
   ```

   Leg 1 runs the check on the current tree (must pass); leg 2 runs it on a scratch `git worktree` copy of HEAD with the patch applied (must fail). The scratch copy is removed and verified gone, and the user's tree and worktree list are left as found. The verdict — `PROVEN`, `VACUOUS`, `FAILS_NOW` or `UNPROVABLE (<reason>)`, a closed set owned by the script's header — is the last line; show it **and both legs' outputs** to the human.
3. **`PROVEN` only:** call `add-rule.sh` with the same `--check` string and `--proof "<dir>/proof.json"`. The writer re-hashes the check and refuses (nothing written, with or without `--confirm`) a missing proof, a non-`PROVEN` proof, or a proof for a different check string. Record the verdict and both outputs in the commit / PR body (D4 — the rule schema has no `proof` member).
4. **Anything else — the D3 fallback:** the rule is **not** added as `must`. Offer it as `--enforcement advisory` with the same `--check` kept as **data** and no `--proof`; `rules-check.sh` never selects an advisory rule, so its check never runs and never counts at a gate.

**Proving writes no stamp** and authorizes no replay: `prove-rule-check.sh` runs a CANDIDATE string passed on argv, **never reads `.agent/rules/`**, and never touches the user-scope stamp — a human still runs `/rules check --confirm` after the rule lands (see `check` below). Advisory adds and adds without `--check` need no proof and behave exactly as before.

**`--applies-to <path-glob>` (path routing, optional flag on `add`, REPEATABLE).** N flags author an N-element `applies_to` array on the new rule; **omit it for `applies_to: null`, i.e. repo-wide** — the default every pre-routing rule carries. `read-rules.sh` acts on it at read time (see `list` above). Patterns are bash `case` globs, **not** `.gitignore` patterns (`*` and `**` are equivalent and both cross `/`; no `!` negation) — the full syntax table is in `skills/rules/SKILL.md` §1. Validated before writing: each pattern must be non-empty and not whitespace-only, free of tab/newline/0x1F (the three the reader neutralizes) and of CR, `..`-free, and neither absolute (`/…`) nor home-relative (`~…`); one bad pattern **aborts the whole add** (non-zero, nothing written), mirroring the reject-never-sanitize discipline of the category guard. Rejected alongside `--retract` like every other add-only flag.

**`--supersedes <rule-id>` (curation/anti-rot, optional flag on `add`).** Stamps a `supersedes` member — naming the id of an OLDER rule this one replaces — onto the *newly-authored* rule object. Purely declarative: the older rule object is left untouched in its file; it is `read-rules.sh` (the reader) that hides it from output at read time (single-hop, non-transitive — "A supersedes B hides B; it does not chase B's own supersedes"). `audit` then reports the hidden rule as `dead_rule`; retracting it is the clean end state (see `audit` below). A malformed / self-referential / dangling `supersedes` is fail-safe-ignored by the reader (demote-never-crash) — self-reference against the about-to-be-created id is additionally rejected at write time. There is no separate `supersede` **action** in this file (unlike `write-lessons.sh`'s `supersede` verb, or `add-orientation.sh`'s `--supersedes` action) — here it is only ever an optional flag on the default ADD action, because the newly-added rule itself *is* the replacement content; no `--replacement` flag exists or is needed.

### `retract` (curation/anti-rot — remove an existing rule, confirm-only)

`retract` is a **new action** on the same sole-writer helper, mutually exclusive with every add-only flag, mirroring `curate-postmortem.sh`'s shape (`--target`/`--reason`/`--replacement`/`--confirm`) and its validate-before-write / fail-loud discipline:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/add-rule.sh" \
  --retract \
  --target "<rule-id>" \    # required — the id of the rule object to remove
  --reason "<text>" \       # required — printed as the one-line provenance record
  --confirm                 # write only when passed (see confirm-only)
```

- `--target` and `--reason` are both **required**; `--replacement` is **ALWAYS REJECTED** on `retract` — a bare removal has no meaningful "replacement" (the inverse of `curate-postmortem.sh`'s own rationale for requiring `--replacement` on its `supersede` verb: "a supersede without a replacement would be an indistinguishable synonym for retract" — here, a replacement on a pure retract is the contradiction).
- The target id is located across every **well-formed** `.agent/rules/*.json` array (`LC_ALL=C` path-sorted, first match); not found ⇒ fail loud, nothing written.
- Confirm-only (identical gate semantics to `add`): writes only on `--confirm` or an interactive TTY confirm; otherwise prints the planned retract and exits without writing.
- Removes the object via temp-file + atomic `mv`; read-back verifies the file still parses as an array and no longer contains the target id.
- **There is no in-store home for the retraction reason** (adding one would violate the curation freeze — see the job brief's Normative encoding contract), so the writer **PRINTS** a one-line provenance record (`retracted rule id=<id> from <file> — reason: <reason>`) to stdout; the commit that lands the removal is the durable record.

### `audit` (§11 — READ-ONLY, PROPOSE-ONLY; re-validates the STANDING store)

`audit` is a **thin caller** of the read-only engine `${CLAUDE_PLUGIN_ROOT}/scripts/audit-rules.sh`. It answers the question `add` cannot: `add` runs the five write-time checks **once, against the store as it stood that day**, and nothing re-validates a rule as the repo drifts underneath it — a scoped path gets renamed, the rule a `supersedes` names gets retracted, a later rule says the opposite. `audit` is the over-time half.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/audit-rules.sh"                     # audit the committed store
bash "${CLAUDE_PLUGIN_ROOT}/scripts/audit-rules.sh" --rules-dir <dir>   # audit another store (read-only)
```

**`audit` is NOT `check` — the two verbs are opposites, and confusing them is a security question, not a naming one.** `check` **EXECUTES** `must` rules' `check` strings behind a human confirmation gate (`rules-check.sh` is the sole executor). `audit` **NEVER EXECUTES a `check`** — it reads the `check` value as **data** and **statically lints** it (is it null, is it whitespace-only), exactly as the reader does. `audit` examines the STORE for correctness; `check` runs the RULES against the repo. `audit` is safe for any unattended caller with zero code-execution risk; `check` is human-invoked only.

The engine, per `audit-rules.sh`:

1. **It has NO write mode and NO write flag** — not "dry-run by default", dry-run ONLY (`harvest-conventions.sh`'s posture: a read-only engine is strictly stronger than an opt-in write flag, because there is no flag that could be passed by accident). An unknown flag is **REFUSED**, never ignored. A run leaves the store **byte-identical**, and the engine asserts that from its own run with a fingerprint taken before the first check and after the last — the store's **re-enumerated `*.json` path list PLUS a per-file content hash**, so a file ADDED or REMOVED mid-run trips the mismatch too, not only an edit to a file already there.
2. **It re-runs `validate-entry.sh`'s five shared checks and reimplements none of them**, loading the helper under the same three-clause LOAD GUARD `add-rule.sh` uses. `duplicate` / `contradiction` / `provenance` are **BLOCKING**; `dead_reference` / `cross_repo` are **ADVISORY** — reported with the matched text, never counted, never exit-bearing (they produced false positives in six consecutive review rounds over prose).
3. **Five store-wide checks** the write-time gate structurally cannot ask: `no_mechanism` (a `must` rule whose `check` is null or whitespace-only), `never_fires` (an `applies_to` glob set matching zero tracked repo paths), `dangling_supersedes` (a `supersedes` naming an id that never existed in the store's committed history — a typo — one still present but skipped, or its own id), `dead_rule` (a rule superseded by a later rule; remedy: one retract), `later_contradiction` (a rule contradicted by a rule added AFTER it). Plus `supersession_cycle` and `skipped_object` — defects the fail-safe reader swallows by design. A `supersedes` whose target existed and was **retracted** is not a finding: it is the one clean end state of a supersession (`add --supersedes A`, then retract A — commit first if A was never committed), listed under `## Resolved supersessions` with the commit that held A and never exit-bearing; where git history cannot decide (a shallow clone), the dangle is UNKNOWN, never clean (`skills/rules/SKILL.md` §11.4, #430).
4. **Every finding carries its EVIDENCE** (the validator's own message, the offending glob, the supersedes edge) — never a bare verdict.
5. **PROPOSE-ONLY: every recommendation names an EXISTING action** — `/rules add --supersedes <id>` or `add-rule.sh --retract --target <id> --reason <text>`. No new write path is introduced and the rule schema is unchanged; `add-rule.sh` stays the sole writer.
6. **Could-not-examine is NEVER reported as clean.** A missing / unreadable / truncated / contract-skewed validator is `UNEXAMINED`; an rc-2 `REFUSE_*_UNCOMPARABLE_SHAPE` from a shared check is `UNKNOWN`; both **exit 2**. This is the opposite posture to `read-rules.sh` (which always exits 0 because a read must never break its caller) and it is deliberate: an audit that cannot examine and exits 0 is worse than no audit. Exit codes: `0` clean · `1` findings · `2` could not examine.
7. **It states its own small-N limit.** With a store of a handful of rules, "0 findings" is a statement about a handful of rules; the engine prints the store size and says so **in its own output**, not only in this doc.
8. **It prints a revisit trigger when parked item 08 becomes actionable (automate-followups/09).** When the store holds at least one standing `must` rule whose `check` is a non-empty string (the complement, among `must` rules, of `no_mechanism`) AND `.supervisor/requirements/proposed/automate-followups-08-setup-rules-ci-offer.md` exists, the report gains a `## Revisit triggers` section with ONE column-0 `rules_gate_trigger:` line naming that file. It is read-only — the engine only `test -f`s the proposed file, never opens, moves or stamps it, and executes no `check` — and it is **never exit-bearing** (the exit code and the finding counts are unchanged). Promotion stays a human moving the file out of `proposed/`. Phase 4.5 now runs this same engine once every run via `scripts/rules-audit-line.sh`, which maps the report to one advisory `rules_audit: clean | findings <n> (<kinds>) | unexamined` line and echoes the `rules_gate_trigger:` line when present (`skills/self-heal-advisory/completion-tail.md` §"Rules-store audit" — it never gates).

The engine passes `--store` a **one-line-per-rule comparison corpus** (`build_compare_corpus`, the same discipline as `add-orientation.sh` / `write-agent-memory.sh`), because `validate_duplicate` / `validate_contradiction` require one line per stored entry — handing them raw JSON trips `REFUSE_*_UNCOMPARABLE_SHAPE` and, if that rc 2 were absorbed, would audit every rule as a silent false "clean". `scripts/test-audit-rules.sh` proves all of the above with mutation controls, and proves the no-execution invariant with a `check` that would create a canary file, asserting the canary never appears.

### `check` (§8 — HUMAN-invoked only)

`check` is a **thin caller** of the sole-execution helper `${CLAUDE_PLUGIN_ROOT}/scripts/rules-check.sh` — it does **not** re-implement check execution in prose. The helper is the ONLY path in the whole slice that runs a STORED rule's `check` (the add-time prover above runs a candidate string before it is stored), and it does so only behind an explicit confirmation gate:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/rules-check.sh" \
  --confirm       # execute the checks (equivalently RULES_CHECK_CONFIRM=1 when --if-stamped is absent, or an interactive TTY confirm)
# bash "${CLAUDE_PLUGIN_ROOT}/scripts/rules-check.sh" --no-cmd       # unattended trust valve: skip ALL execution
# bash "${CLAUDE_PLUGIN_ROOT}/scripts/rules-check.sh" --if-stamped   # unattended REPLAY of an already-confirmed run — see "Stamp semantics" below
```

The helper, per `rules-check.sh` (mechanizing SKILL.md §8):

- **Reads the store DIRECTLY via jq** for the RAW `.check` string — reusing `read-rules.sh`'s per-object validation + `LC_ALL=C` first-seen-`id`-wins dedup. It **never parses the reader's human-facing markdown** (whose `gsub("[\t\n]"; " ")` render is LOSSY); the executed command is **byte-exact** to the authored rule.
- Runs ONLY `must` rules whose `check` is a **non-null string** (advisory rules and null-check rules are skipped — never run).
- Each selected command runs from the **repo root** via `bash -c`, **DISPLAYED before running**, and an **aggregate pass/fail** summary is printed.
- **Confirmation gate:** executes ONLY after explicit confirmation — an interactive TTY prompt, `--confirm`, or `RULES_CHECK_CONFIRM=1` (the env var counts ONLY without `--if-stamped` — see below). Under **non-interactive / no-confirm / no `--if-stamped`** (CI, stdin-not-tty, no flag) it runs **nothing** and reports `skipped — needs confirmation` for each.
- **Default-off unattended valve `--no-cmd` (or `RULES_CHECK_NO_CMD=1`)** skips all execution, recording `cmd execution disabled` — and **`--no-cmd` WINS over `--confirm` AND `--if-stamped`** if any are passed together (fail-safe). This mirrors `run-ground-truth.sh --no-cmd`, the trust valve for machine/unattended callers.
- **`--if-stamped` (executable-rule-candidates/01) — the unattended REPLAY valve, non-interactive, NEVER prompts.** Precedence, top-down: `--list-selected` (read-only enumeration; executes nothing) > `--no-cmd` > argv `--confirm` (or `RULES_CHECK_CONFIRM=1` only when `--if-stamped` is absent) > `--if-stamped` > TTY-yes > default-skip. Two consequences: **under `--if-stamped` the `RULES_CHECK_CONFIRM` env var is ignored** — only an explicit argv `--confirm` confirms, so an ambient env confirm cannot run an unstamped set and then write the stamp that launders it; and `--if-stamped` is evaluated **before** the TTY prompt, so it never prompts even on a terminal. See "Stamp semantics" below for what it replays and why.
- **`--list-gateable` (automate-followups/07) — read-only, executes nothing, exits 0.** Prints `id<TAB>countable|advisory<TAB><reason>` per selected id: a rule is COUNTABLE by the gate only when its human-declared `binds` array (the repo files the check executes, hashed into the stamp) covers every tracked file the check is seen to invoke. Contract: `skills/rules/SKILL.md` §8.1/§8.2.
- **One unattended GATE, for countable checks only** — `--confirm`/TTY use stays human-invoked only. `scripts/rules-gate-verdict.sh` replays `--if-stamped` and a stamped FAILING countable check is a BLOCKING Phase 4.5 finding, blocks the drain's `READY`, and parks the `--auto-merge` gate (`skills/rules/SKILL.md` §8). `run-ground-truth.sh`'s `rule:` bullet delegation and worker Step 5's `worker-rule-selfcheck.sh` (a REPORT-ONLY `rule:` deviations entry) stay advisory; `unstamped`, `cmd_disabled` and advisory rules never gate Phase 4.5 or the drain, except an `unstamped` after a countable check FAILED earlier in the same Phase 4.5 loop or drain, which escalates `rules_fail_then_unstamped` (automate-followups/18).

#### Stamp semantics (executable-rule-candidates/01)

`.agent/rules/*.json` is **repo-committed and model-writable inside an unreviewed PR** — unlike a Launch-Pad-authored Supervisor-Ready Brief, which only ever saves after an explicit human Phase 6 approval, a `.agent/rules/` object has no such gate. So `check` **execution is keyed to a fact recorded OUTSIDE the repo**, on the confirming human's own machine, rather than to anything a PR can carry:

- **On a genuine `--confirm` (or `RULES_CHECK_CONFIRM=1` without `--if-stamped` / TTY-`y`) run**, `rules-check.sh` writes `{git_common_dir, repo_root, hash, ts, countable}` (`countable` = the gate-countable id set at confirm time, read back only by the merge/review gate — `skills/rules/SKILL.md` §8.1), keyed by `git_common_dir`, to `~/.claude/loomwright/rules-check-stamp.json` — a **user-scope** file, in the SAME directory red-team-hardening item 02 established for `egress.json`, but its OWN separate file (never `egress.json` itself, which is telemetry-specific). `hash` is a sha256 over the sorted `id\tcheck` lines of exactly the must-rule set that run selected — so the stamp can never describe a different set than the one a human actually watched run.
- **`--if-stamped` replays that confirmation, non-interactively:** it recomputes the live hash of the SAME selection and compares it to the stamp for the current **repository** — keyed by the physical `git rev-parse --git-common-dir`, which every linked worktree shares (so a set confirmed in the main checkout replays in an `/automate` worktree of the same repo; a separate clone has its own key; `repo_root` in the record is informational only). Equal ⇒ run with no prompt, same output shape as `--confirm`. Unequal or absent ⇒ `[SKIP] all (unstamped)`, `Checks passed: 0/0`, exit 0 — nothing runs.
- **A rule edit invalidates the stamp.** Any change to an `id` or a `check` in the selected set — including a single byte — changes the hash, so `--if-stamped` reports `unstamped` again until a human re-runs `/rules check --confirm` on their own machine.
- **Deliberately per-user-per-machine (per repository on that machine), never shared.** The stamp is NOT committed, NOT synced, and NOT valid across machines or CI — every other machine and CI itself replay `unstamped` until *their own* human confirms there, once. This is the opposite mechanism from `exec-acceptance-lib.sh`'s brief-embedded `sha256:` stamp line (red-team-hardening item 05, used for a brief's `## Executable Acceptance` `cmd:` bullets): that stamp lives INSIDE a human-approved brief because the brief itself is the gate; a `.agent/rules/` object has no equivalent gate, so reusing that pattern here would put the "human already confirmed this" fact back inside the repo — exactly what this design exists to avoid.
- **Honest limit — no lock:** the stamp write is last-writer-wins; a lost record just replays `unstamped` until re-confirmed (fail-closed). A stamp file that is valid JSON but not an object is warned about on stderr and never clobbered; a failed write is warned about too.
- **This is a replay, not a new execution mode:** a stamped check that fails still fails under `--if-stamped`, exactly as it would under `--confirm` — the stamp records that a human confirmed *this set*, never that every check in it currently passes.

## Trust boundary (`check` is arbitrary shell — §9)

A `check` value is **arbitrary shell authored by anyone who cloned or PR'd the repo** — untrusted data everywhere except on the explicit, human-confirmed paths below (`rules-check.sh` for a stored check, `prove-rule-check.sh` for a candidate before it is stored):

- **The reader (`read-rules.sh`) emits `check` as DATA and the `check` is never executed by the reader** — there is no code path in it that runs a `check`. Safe for any unattended caller (a hook, a worker, a future enforcement seam) with zero code-execution risk.
- **`/rules check` requires confirmation** — it is HUMAN-invoked only, DISPLAYS each `must`-rule's `check`, and runs it ONLY after explicit confirmation. It never blind-executes a check authored by a cloning teammate.
- **`prove-rule-check.sh` is a confirm-gated runner of a CANDIDATE check string**, used only by the `add` proof step above and by `/dreaming`'s "Accept rule WITH check". It takes the check from argv, never reads `.agent/rules/`, displays the check and the patch before anything runs, runs nothing without `--confirm` or a TTY `y`, and writes no stamp. `rules-check.sh` remains the sole executor of a STORED rule's `check`.
- **Unattended execution of `check` commands is now MECHANIZED + GATED in `rules-check.sh`** — its default-off `--no-cmd` valve (which WINS over `--confirm` AND `--if-stamped`) inherits `run-ground-truth.sh --no-cmd`'s machine-authored trust boundary (the same boundary Plan Reviewer Criterion 14 enforces). The worker's spawn-time paste, the Code Reviewer's own read (`agents/code-reviewer.md` Context Setup step 4a) and the SessionStart nudge consume the reader alone — which surfaces each `check` as DATA and never executes it. **Two stages call `rules-check.sh` with execution enabled** — Phase 4.5 (its advisory replay and `run-ground-truth.sh`'s `rule:` delegation) and worker Step 5 (`worker-rule-selfcheck.sh`) — and all of them call only `rules-check.sh --if-stamped`, which only ever replays a set a human already confirmed on THAT SAME MACHINE (see "Stamp semantics" above) — it never gates `heal_decision` and enters no fix loop.

## See Also
- `skills/rules/SKILL.md` — the protocol authority (schema, validation, merge order, read/write/check contracts, trust boundary).
- `scripts/read-rules.sh` — the fail-safe advisory reader (`set -uo pipefail`, always exits 0, READ-ONLY, never executes a `check`); its header docstring is the authority on `applies_to` path routing and the `case`-glob semantics.
- `scripts/audit-rules.sh` — the read-only, propose-only store auditor (never executes a `check`; re-validates the standing store over time — see `audit` above).
- `commands/setup.md` — the `/setup twin` bootstrap module was retired with the graphify tier (a deliberate omission, not an oversight — see `commands/setup.md`'s own note and `CHANGELOG.md`); cold-start convention seeding is `/setup rules`, and `/rules` maintains the committed conventions. Shares the check/report/offer/apply/verify confirmed-write discipline.
