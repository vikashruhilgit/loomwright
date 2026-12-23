---
name: rules
description: 'Protocol authority for the /rules command and the committed .agent/rules/ house-rules substrate — the rule JSON schema + per-object fail-safe-skip validation, the `applies_to` path-routing read contract (bash `case` globs, fail-OPEN on every ambiguity and on a zero-arg call, resolved AFTER supersession), the scan-to-suggest spec, the advisory/must/no-op-when-absent reader contract (read-rules.sh), the /rules add atomic-append and /rules retract remove-only write disciplines (add-rule.sh, optional `--supersedes`), the /rules check human-confirmed execution semantics (rules-check.sh), the single-hop supersession read contract, the READ-ONLY/PROPOSE-ONLY `/rules audit` of the standing store (audit-rules.sh: never executes a `check`, fails CLOSED on could-not-examine), and the check-is-arbitrary-shell trust boundary (unattended `check` execution GATED via rules-check.sh --no-cmd). Use when running /rules or modifying any part of the rules substrate.'
version: "1.4.2"
lastUpdated: "2026-12-22"
---

# Rules Skill

Protocol authority for `/rules` (see `${CLAUDE_PLUGIN_ROOT}/commands/rules.md` for the user-facing flows). The command owns orchestration and UX; this skill owns the schema, the contracts, and the trust boundary. When the two disagree, **this skill wins**.

> This is a **reference contract** skill (markdown prose, NOT executable code), in the same spirit as `skills/setup/SKILL.md` and `skills/automate-loop/SKILL.md`. There is **no `-runner` agent** — `/rules` is inline-only (agents stay 14).

`.agent/rules/` is the plugin's **first committed-convention surface**: a single, version-controlled source of truth for project conventions so an implementer can read them on the DO side, not only get caught on the REVIEW side. Slice #3b-i shipped the **SUBSTRATE** — the store, the schema, the fail-safe reader, and the `/rules` authoring command. **Slice #3b-ii (this skill's current state) adds ADVISORY enforcement:** the reader is now consumed (advisorily, never-gating) at the worker / Phase 4.5-self-heal / Code Reviewer / SessionStart-nudge seams (automate-followups/07 later added ONE gate outside the reader — a stamped, gate-countable `must` check that fails, §8); the `/rules add` write path is mechanized into the sole-writer `add-rule.sh` (with a real path-traversal-rejection test); and `/rules check` is mechanized into `rules-check.sh` with a default-off `--no-cmd` unattended trust valve. The reader still emits `check` as DATA and **NEVER executes it**. (Company-base ↔ per-project layering and Tier-3 learned conventions remain deferred — §10.)

---

## When to Use

- Executing any `/rules` flow (the command reads this skill at Step 0): `list`, `suggest`, `add`, `retract`, `audit`, `check`.
- Implementing or modifying `read-rules.sh` — the reader conforms to the contract below, never the reverse.
- Reviewing changes that touch `.agent/rules/` or the rules reader/command.

## When NOT to Use

- Project memory / lessons — those live in `.claude/agent-memory/` and `.supervisor/` (gitignored, per-user) and are read via `read-project-memory.sh` / `read-lessons.sh`. `.agent/rules/` is **committed** and travels with the repo.
- Enforcement at the worker / Phase 4.5 / Code Reviewer / nudge seams is now WIRED (advisory, never-gating) in slice #3b-ii — the reader is consumed at those seams, but it is context enrichment, not a gate. The ONE gating exception is a human-stamped, gate-countable `must` check that FAILS (automate-followups/07, §8/§8.1) — the reader itself still gates nothing.
- Cold-start seeding of a fresh repo — that is the `/setup rules` module's job (portable seeds, confirmed writes); `/rules` *maintains* the store. (The former `/setup twin` bootstrap was retired with the graphify tier.)

---

## §1 — The rule schema

`.agent/rules/` is a **version-controlled** directory (NOT gitignored — unlike `.supervisor/`) holding **zero-or-more `*.json` files, each a JSON ARRAY of rule objects**. Each rule object:

```json
{
  "id": "version-validate-version-script-must-pass",
  "category": "version",
  "statement": "scripts/validate-version.sh must exit 0 before a version bump lands.",
  "enforcement": "must",
  "check": "bash scripts/validate-version.sh",
  "provenance": { "source": "/rules add", "added": "2026-06-30T12:00:00Z" },
  "applies_to": null
}
```

| Field | Type | Required | Rule |
|---|---|---|---|
| `id` | string | **yes** | UNIQUE across the merged set (see §2 merge order). |
| `category` | string | **yes** | The convention's category; also drives the target filename for `/rules add` (slugified — §7). |
| `statement` | string | **yes** | The human-readable rule text. |
| `enforcement` | enum | **yes** | EXACTLY one of `advisory` \| `must`. Any other value ⇒ the object is SKIPPED (§2). |
| `check` | string \| null | **yes** | A runnable shell string OR `null`. **Emitted as DATA only by the reader — NEVER executed by it** (§5, §9). |
| `provenance` | object | **yes** | e.g. `{source, added, ...}`. `source` records who/what added the rule; `added` is a UTC ISO-8601 timestamp. |
| `applies_to` | `null` \| array of path globs | **no (optional)** | **ACTIVE path routing (§3).** `null` or absent ⇒ the rule is **repo-wide**. A **non-empty array of strings** ⇒ the rule is emitted only when a touched path matches one of its globs. Every other shape (non-array, non-string element, empty array) **fails OPEN** — the rule is emitted repo-wide plus a diagnostic. Authored via `/rules add --applies-to <glob>` (repeatable — §7). **Read the glob-syntax note below before writing one.** |
| `binds` | `null` \| array of repo-relative path strings | **no (optional)** | **Gate countability + stamp binding (automate-followups/07, §8.1).** "The repo-tracked files this `check` EXECUTES; their CONTENT is part of what the confirming human approved." Absent / `null` ⇒ the rule is **advisory** to the gate (`binds_undeclared` — nothing a human did not declare is counted). An explicit `[]` asserts "this check executes no repo file". A non-empty array appends each bound file's sha256 to the stamp hash input, so a PR that edits a bound file makes the set `unstamped`. Same path space as `applies_to`; an absolute / `..`-bearing / `~` / untracked path or a non-string element ⇒ `binds_invalid` (advisory). Hand-authored JSON — `/rules add` has no `--binds` flag. Read ONLY by `rules-check.sh` (`--list-gateable` and the hash), never by the reader. |
| `supersedes` | string (rule `id`) | **no (optional)** | **Curation/anti-rot.** Names the `id` of an OLDER rule this one replaces. A LIVE rule's `supersedes` HIDES the named rule from `read-rules.sh` output (single-hop, non-transitive — see §5). Stamped only via `/rules add --supersedes <rule-id>`; OMITTED entirely (never an explicit `null`) when not supplied. A malformed / self-referential / dangling value is fail-safe-ignored by the reader (demote-never-crash, §5) — never a crash, never a suppression of the entry that carries it. |

The `check` value is **arbitrary shell** authored by anyone who clones or PRs the repo. Treat it as untrusted data everywhere except the one human-invoked + confirmed path (§8, §9).

### `applies_to` glob syntax — bash `case` globs, **NOT** `.gitignore` syntax

Matching is a **native bash `case` glob**, chosen because it is portable by construction (no `shopt -s globstar`, no `extglob`, no GNU/BSD tool-flavour divergence) and because matching must never happen inside `jq`. Read this before authoring a pattern — the semantics differ from the syntax most people have in their fingers:

| | `case`-glob (what `applies_to` uses) | `.gitignore` (what you may be expecting) |
|---|---|---|
| `*` | Matches **any** characters **including `/`** | Stops at `/` |
| `**` | **Identical to `*`** — no special meaning | "any number of directories" |
| Anchoring | Matched against the **whole** path string, so effectively anchored at **both** ends | Leading `/` anchors to the repo root |
| Negation (`!pattern`) | **Not supported** — a `!` is just a literal character | Re-includes a previously excluded path |
| Directory suffix (`dir/`) | Not special; matches a path literally ending in `/`, which no touched path does | Matches the directory's contents |

Consequences worth internalizing:

- `"loomwright/scripts/*"` matches `loomwright/scripts/a/b/c.sh` — the `*` **crosses `/`**. If you want a single directory level, there is no way to express it here; scope by prefix instead.
- Because a pattern is matched against the whole path, `"*.md"` matches `docs/a/b/c.md` **and** `README.md`, while `"docs"` matches **only** the literal path `docs` — for a subtree you want `"docs/*"` (or, equivalently, `"docs/**"`).
- Touched paths arrive **repo-relative**, exactly as the seams pass them. An absolute or `../`-bearing pattern could therefore only ever match nothing, which is why `/rules add --applies-to` rejects both at write time (§7).
- A `|` inside a pattern is a **literal** character, never `case` alternation — the `case` statement is parsed before the pattern is expanded, so a pattern can never smuggle in extra branches. Use one `--applies-to` flag per alternative.

---

## §2 — Per-object validation (fail-safe-skip) + deterministic merge order

The reader validates **each rule object independently** and SKIPS — never crashes on — any object that:

- is missing a required field (`id` / `category` / `statement` / `enforcement` / `check` / `provenance`), OR
- carries an unknown `enforcement` value (anything other than `advisory` / `must`), OR
- duplicates an `id` already seen in the merged set.

A skipped object is dropped from output and gets a **one-line diagnostic to `.supervisor/logs/`** (NEVER to stdout). The reader STILL exits 0 and STILL emits every remaining valid rule. A single malformed object never suppresses its valid siblings.

**Deterministic merge order (so "first-seen `id` wins" is reproducible):**

1. Glob `.agent/rules/*.json` and process the files in **`LC_ALL=C` repo-relative-path-sorted** order.
2. Within each file, process the array **by index**.
3. The **FIRST valid occurrence** of an `id` wins; any later object with the same `id` is a duplicate and is SKIPPED.

This makes the merged set a pure function of the committed files — identical across runs and across machines.

**Injection safety (jq-only):** untrusted rule text (statements, checks, ids, paths) enters jq ONLY by jq reading the rule file as a **positional file-path argument** (`jq … "$file"`, the path sourced from `find`, never from rule content); the only flag-passed value is `--argjson fi`, the trusted integer file index. Rule text is NEVER string-interpolated into a shell command or into a jq program, and the jq program text is fixed. (The `/rules add` **write** path is the one place that uses `jq -n --arg` — see §7 — to build a new object from user input without interpolation.)

---

## §3 — "applicable" = valid, non-superseded, **and routed in** (`applies_to`)

`applies_to` is **ACTIVE**: it is an explicit, tested path filter, not a heuristic. Nothing here guesses which rules apply to a change — a rule is scoped only by patterns its author wrote down.

A rule is emitted when **all three** hold:

1. it survives per-object validation (§2), **and**
2. it is not hidden by a live `supersedes` edge (§5), **and**
3. `rule_applies` says it is in scope for this call:
   - `applies_to` **`null` or absent** ⇒ **repo-wide**, always emitted (the default, and what every rule authored before routing carries);
   - a **non-empty array of strings** ⇒ emitted iff **some** touched path matches **some** pattern (bash `case` glob — see the syntax table in §1);
   - **any other shape** — non-array, array containing a non-string, empty array — ⇒ **MALFORMED ⇒ fail OPEN**: the rule is emitted repo-wide and a one-line diagnostic goes to stderr + `.supervisor/logs/memory.log` (never stdout);
   - **zero positional args** ⇒ **fail OPEN for every rule** — see the next paragraph.

**The no-arg call is repo-wide, and that is load-bearing.** `scripts/session-resume.sh`'s `rules_nudge()` calls the reader with **no arguments** and fires a "no house rules found" SessionStart nudge when stdout is **empty**. An empty touched-path set therefore cannot mean "nothing matches" — that would make every repo that *has* rules start nudging as if it had none, in a firing surface CLAUDE.md calls pinned. Zero args means "no scope was supplied": an absence of information, not a negative match.

**Order of operations is `validate/dedup → supersession → routing`, deliberately.** Supersession answers *"which rule is current?"* — a property of the **store**, identical on every call. Routing answers *"which current rules are relevant to the paths this caller touched?"* — a property of the **call**. If routing ran first, a **retired** rule would **resurrect** on any call whose path set happened to route its replacement away, making the store's own curation decision depend on the caller's diff. So a rule routed out of one call still hides exactly what it would otherwise have hidden. (Pinned by `test-read-rules.sh` case (k); rationale restated in `read-rules.sh`'s header docstring.)

---

## §4 — Reader input contract (no-hang)

`read-rules.sh` mirrors `read-postmortem.sh`:

- It accepts **OPTIONAL positional args**, and they are the **routing scope**: each arg is a repo-relative touched path, filtered against `applies_to` per §3. **They change the output** — a rule scoped away from every supplied path is absent from stdout. Passing **no** args is the repo-wide call (§3).
- It **NEVER blocks on stdin in a non-TTY context.** Args take precedence; **if no args are given AND stdin is not a TTY, the reader does NOT read stdin.** So a future hook / agent caller (whose stdin is an open-but-idle pipe) can never hang it.

---

## §5 — The READ contract (advisory / must / no-op-when-absent)

`read-rules.sh` is the fail-safe reader — same idiom as `read-postmortem.sh` / `read-lessons.sh`:

- **Shell discipline:** `set -uo pipefail` — **NO `set -e`** ("a read must never break its caller").
- **ALWAYS exits 0.** Absent `.agent/rules/` dir, empty dir, malformed JSON, and `jq` unavailable ALL → emit nothing, exit 0.
- **READ-ONLY.** Writes nothing except optional diagnostics to stderr / `.supervisor/logs/`.
- **Output when rules apply:** an advisory markdown block headed exactly:

  `## Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)`

  listing each applicable rule with its `statement`, its `category`, **`must` flagged** (advisory rules unflagged), and its `check` shown as **DATA only** (text — never run). Emit rules in a **deterministic order** (e.g. category then id) so output is stable across runs.
- **Empty when nothing applies:** emits NOTHING (no banner) when no valid rule exists — so machine consumers can gate on **non-empty stdout**.
- **`--with-ids` (opt-in, exact token only — plan-time-rule-routing).** Adds, directly after each statement bullet, `  - id: <id>` and `  - enforcement: <advisory|must>` (a `must` rule's statement bullet is also prefixed `[MUST] `). Every other argument stays a touched path; routing, validation, dedup and supersession are unchanged, and output WITHOUT the flag is byte-identical to before, so the worker paste and the Phase 4.5 seam are untouched.
- **`--ref <git-ref>` (opt-in).** Reads `.agent/rules/*.json` as of that ref through git objects only (`git ls-tree` + `git cat-file blob`, regular files directly under the dir), then runs the same validation, dedup, supersession and routing. An absent rules dir at the ref means no rules. A ref that cannot be read (missing value, `--ref=<x>`, a value starting with `-`, a repeated `--ref`, not a commit, a failed git read) emits NOTHING, prints the reason on stderr and exits 0. It never falls back to the working tree. The Code Reviewer's step 4a and Phase 4.5's house-rules advisory pass `--ref origin/<base>`, so a PR that edits `.agent/rules/` cannot change the rules it is reviewed by.
- **Plan-side consumer (Launch Pad Phase 3 action 0c).** Launch Pad runs `read-rules.sh --with-ids <File-Impact-Map paths>` (paths as arguments, per §4), copies the block into the brief's `## House Rules` section (banner demoted to a `> ` line), emits a `- rule: <id>` Executable Acceptance bullet per applicable checkable `must` rule, and pastes the block to Plan Reviewer as `--- APPLICABLE RULES ---`, where Criterion 17 (`rule_conformance`) gates it. Empty output ⇒ none of the three is emitted. An AC contradicting an applicable advisory rule is NEEDS_HUMAN under 17c unless the brief's `## Rule conflicts (open decisions)` section carries an owner `Rule override:` line; a scope line declaring the violation out of scope is not one.
- **Requirement-side consumer (Product Owner §"3a. Pre-persist house-rule check", #432).** After drafting the stories and before persisting anything, Product Owner runs `read-rules.sh --with-ids <Touches paths>` and writes every AC↔rule contradiction into the story's `## Rule conflicts (open decisions)` section for the owner to decide; it never resolves one itself. Launch Pad copies that section into the brief verbatim.
- **The invariant (§9):** the reader emits each `check` as data and **NEVER executes it** — there is no code path in the reader that runs a `check` value. This is what makes the reader safe to call from a future unattended seam with zero code-execution risk.
- **Supersession (curation/anti-rot, single-hop, non-transitive):** a LIVE (validation-surviving) rule's `supersedes` field HIDES the rule it names from this reader's output. "A supersedes B hides B; it does not chase B's own `supersedes`" — cycles cannot loop by construction. A `supersedes` value is a hiding edge ONLY when it is a non-null string naming another LIVE rule's `id`; a malformed, self-referential, or dangling `supersedes` is **fail-safe-ignored** (demote-never-crash) — the entry carrying it is still emitted normally, and the reader still exits 0 unconditionally. A supersedes **cycle of ANY length** (a mutual 2-entry `A⇄B`, or an n-hop `A→B→C→A`) is fail-safe-ignored on every side — every member of the cycle stays VISIBLE rather than hidden or looped. A node OUTSIDE a cycle whose `supersedes` points into it keeps its live single-hop edge (so an external `D` naming `A` still hides `A`, while the cycle members `A`/`B`/`C` remain visible among themselves).

---

## §6 — The scan-to-suggest spec (`/rules suggest`)

`/rules suggest` analyzes the repo and **PROPOSES** rules; it **never blank-slate-asks, never auto-writes**:

- **Scanner (degrades gracefully, never blocks):**
  - **Always:** grep / glob / read of the repo (conventions visible in code, config, existing docs).
  - `claude-md-validation` patterns (the conventions a well-formed CLAUDE.md already encodes).
- **Output:** a list of PROPOSED rule objects (with suggested `category` / `statement` / `enforcement` / `check`), surfaced for human review.
- **Human-confirmed:** nothing is written without explicit user confirmation. On confirm, each accepted proposal goes through the `/rules add` write discipline (§7).
- **Never blocks** and never auto-applies.

---

## §7 — `/rules add` write discipline (exact)

Append-only authoring. The discipline mirrors the setup settings-merge (parse-gate → atomic write → verify). **Writes ONLY on explicit user confirmation — never blind-write.** Never edits or removes an existing rule in this slice (append-only).

1. **Target filename = slugified category (path containment).** The target file is `.agent/rules/<category-slug>.json` where `<category-slug>` is the `category` lowercased and reduced to `[a-z0-9-]` only. **REJECT / sanitize** any `category` that contains `/`, `..`, a leading dot, shell metacharacters, or is empty after slugging — so the write can **NEVER escape `.agent/rules/`** (it is always a single path segment under that dir). An invalid category aborts the add (never falls through to a default path).
2. **Parse-gate the existing target.** If `.agent/rules/<category-slug>.json` exists, gate it with `jq -e 'type=="array"'`. **ABORT — never clobber —** on malformed JSON OR valid-but-non-array JSON (rule files MUST be arrays). If absent, the file is created as a **single-element array**.
3. **Deterministic unique `id`.** `id = "<category-slug>-<statement-slug>"`. On collision (the id already exists in the **merged set**, not just the target file), append a numeric `-N` suffix (`-2`, `-3`, …) until unique.
4. **Stamp provenance.** Set `provenance.source = "/rules add"` (or the user-provided source) and `provenance.added = <UTC ISO-8601>`.
5. **Append via jq, atomically.** Build the new object with `jq -n --arg …` (never string-interpolate untrusted input), append to the array, write to a **temp file**, then **atomic `mv`** over the target.
6. **Verify.** Read the appended rule back (e.g. via `read-rules.sh` or a `jq` re-parse) to confirm it landed and parses.
7. **A `must` rule with a `check` needs a PROVEN proof (verified rule checks, owner decision D2).** A check that passes today proves nothing on its own — `true`, a grep for an always-present token, or a path typo pass forever, and once stamped and gate-countable such a check is a green signal at Phase 4.5, the drain and `gate-eval` condition 7 that cannot fail. So before the write, the caller runs `scripts/prove-rule-check.sh --check <str> --counterexample <patch> --out <proof> --confirm`: leg 1 runs the check on the current tree (must pass), leg 2 runs it on a scratch `git worktree` copy of HEAD with the counterexample patch — one hand-written violation of the rule (D1) — applied (must fail). The verdict set (`PROVEN` / `VACUOUS` / `FAILS_NOW` / `UNPROVABLE (<reason>)`) is owned by that script's header. `add-rule.sh --enforcement must --check X` then requires `--proof <file>` and refuses — with or without `--confirm`, nothing written — a missing proof, a proof whose verdict is not `PROVEN`, or a proof recorded for a different check string (it re-hashes `X`). **A candidate that does not prove `PROVEN` is offered as `advisory` with the check kept as data (D3)** — `rules-check.sh` never selects an advisory rule, so it never counts at a gate. The proof is recorded in the commit / PR body, never in the rule (D4 — the schema stays frozen). Advisory adds and check-less adds need no proof and are unchanged. Proving writes no stamp: a human still runs `/rules check --confirm` to authorize replay (§8.1).

**`--applies-to <glob>` (path routing, optional, REPEATABLE).** An optional flag on the ADD action. N flags author an N-element `applies_to` array, in the order supplied; **omitted ⇒ `applies_to: null`** (repo-wide — the historical default, and the value every pre-routing rule carries). Patterns are bash `case` globs, **not** `.gitignore` patterns — read the syntax table in §1 before writing one. Validated at write time so this writer can never author a scope that is silently dead or that walks out of the repo: each pattern must be non-empty **and not whitespace-only** (both match nothing — a silent dead rule), free of **tab, newline, and 0x1F** — the exact three the reader neutralizes inside a pattern (`gsub` in `read-rules.sh`'s `route_spec`), so accepting one would store a pattern that means something other than what was typed, and 0x1F is additionally the route cell's own join delimiter — free of **CR** (rejected by the writer as a line-ending hazard; the reader does **not** strip CR), free of `..`, and neither absolute (`/…`) nor home-relative (`~…`) — touched paths arrive repo-relative, so such a pattern could only ever match nothing. A rejection **aborts the whole add** (non-zero, nothing written), never a partial apply — the same reject-never-sanitize discipline as the `category` guard.

**`--supersedes <rule-id>` (curation/anti-rot, optional).** An optional flag on the ADD action — NOT a separate verb. Stamps a `supersedes` member on the newly-authored object naming the id of an OLDER rule it replaces; OMITTED entirely (never an explicit `null`) when not supplied. Purely declarative: the named older rule is left untouched in its file — `read-rules.sh` is what hides it at read time (§5). `/rules audit` then reports the hidden rule as `dead_rule` until it is retracted; retracting it is the supersession's one clean end state (§11.4). Validated non-empty and newline-free at write time; a self-reference against the about-to-be-created id is rejected (exit non-zero); a dangling/unresolvable target is **not** rejected at write time (rejecting it would be a stricter, divergent policy from the reader's own fail-safe tolerance of a dangling `supersedes`). No `--replacement` flag exists here — the newly-added rule itself *is* the replacement content, unlike `retract` (§7.5) where a bare removal has no replacement to name.

---

## §7.5 — `/rules retract` write discipline (exact)

**Curation/anti-rot** added a second write action, `retract`, mirroring `curate-postmortem.sh`'s shape (`--target`/`--reason`/`--replacement`/`--confirm`) and its validate-before-write / fail-loud discipline — mechanized in the same sole-writer, `add-rule.sh`.

1. **Mutually exclusive.** `--retract` cannot be combined with any add-only flag — the authoritative list is `add-rule.sh`'s own R1 rejection message (`rejected: --retract cannot be combined with add-only flags (…)`), deliberately not restated here — combining them is rejected outright (non-zero), never silently ignored.
2. **`--target <rule-id>` required** — non-empty, newline/CR-free.
3. **`--reason <text>` required** — non-empty; this is the text printed in the provenance record (there is no in-store home for it — see below).
4. **`--replacement` is ALWAYS REJECTED** on `retract` (non-zero) — the inverse of `curate-postmortem.sh`'s own rationale for requiring `--replacement` on its `supersede` verb ("a supersede without a replacement would be an indistinguishable synonym for retract"): here, a replacement on a pure retract is the contradiction.
5. **Locate the target** across every **well-formed** (`jq -e 'type=="array"'`) `.agent/rules/*.json` array, `LC_ALL=C` path-sorted, first match. Not found (including "found only inside a malformed sibling file") ⇒ fail loud, nothing written.
6. **Confirm-only** — identical gate semantics to `add`: writes only on `--confirm` or an interactive TTY confirm; otherwise prints the planned retract and exits 0 without writing.
7. **Remove via temp-file + atomic `mv`** (never a partial/in-place edit); **read-back verify** the file still parses as an array AND no longer contains the target id.
8. **No in-store home for the reason.** `.agent/rules/` keeps `provenance` as a field INSIDE each rule object — deleting the object deletes its provenance, and adding a sidecar file for a post-deletion reason would violate the curation freeze (no new stores). The writer instead **PRINTS** a single provenance line to stdout naming the id, source file, and reason — this **IS** the durable record; the commit that lands the removal is the audit trail. There is **no in-place `retracted: true` marker** anywhere in this store — retraction REMOVES the object, matching the same "removes, not marks" semantics `write-lessons.sh retract` already ships for the lessons store.

---

## §8 — `/rules check` execution semantics

`/rules check` (`--confirm`/TTY) is the ONLY path in this slice that runs a STORED rule's `check` on a fresh HUMAN confirmation (`scripts/prove-rule-check.sh`, §9, runs a CANDIDATE string before it is stored, and never reads the store); `--if-stamped` (§8.1) is a second, non-interactive path that only ever REPLAYS a confirmation a human already gave, ON THIS SAME MACHINE:

- Runs ONLY `must` rules whose `check` is **non-null** (advisory rules and null-check rules are skipped).
- Each command runs from the **repo root** via `bash -c`.
- **Every command is DISPLAYED before running.** Under `--confirm`/TTY-yes it executes only after explicit confirmation; under a valid `--if-stamped` replay it executes with no prompt (see §8.1).
- Under **non-interactive / no-confirm / no valid stamp** (CI, stdin-not-tty, or no flag), it does **NOT run any check** — it reports `skipped — needs confirmation` (or, under `--if-stamped` with no valid stamp, `[SKIP] all (unstamped)`).
- Reports an **aggregate pass/fail** summary at the end.
- **One gating consumer since automate-followups/07 (owner decisions D1–D4, 2026-09-28; CLAUDE.md §"Failure-Mode Invariants").** `--confirm`/TTY use stays human-invoked only. `--if-stamped` is replayed unattended by `scripts/rules-gate-verdict.sh` — the ONE fail-CLOSED verdict helper — and a stamped FAILING check of a gate-COUNTABLE rule (§8.1 `binds`, §8.2 `--list-gateable`) becomes a BLOCKING Phase 4.5 finding (`skills/self-heal-advisory/SKILL.md`), blocks the drain's `READY` (`skills/review-heal/SKILL.md` §"READY redefinition") and parks the `--auto-merge` gate (condition 7, `skills/automate-loop/SKILL.md` §10). `unstamped`, `cmd_disabled`, advisory (non-countable) rules and the worker Step 5 self-check stay advisory (except an `unstamped` after a countable FAIL earlier in the same loop or drain — `rules_fail_then_unstamped`, below) — the worker seam never gates a worker's `status`.

### §8.1 — `--if-stamped` and the content-keyed user-scope stamp (executable-rule-candidates/01)

`.agent/rules/*.json` is **repo-committed and MODEL-WRITABLE inside an unreviewed PR** — unlike a Launch-Pad-authored Supervisor-Ready Brief, which only ever saves after an explicit human Phase 6 approval, a `.agent/rules/` object has no such gate. So unattended replay of a `check` cannot be keyed to anything the repo itself carries; it is keyed to a fact recorded OUTSIDE the repo, on the confirming human's own machine:

- **The stamp.** A genuine `--confirm` (or `RULES_CHECK_CONFIRM=1` without `--if-stamped` / TTY-`y`) run writes `{git_common_dir, repo_root, hash, ts, countable}` — keyed by `git_common_dir` — to `rules-check-stamp.json` in the per-user Loomwright config directory under `$HOME` (exact path: `commands/rules.md` §"Stamp semantics") — USER scope, the SAME directory red-team-hardening item 02 established for `egress.json`, but its OWN, separate file (never `egress.json` itself, which is telemetry-specific). `hash` is a sha256 over the sorted `id\tcheck` lines of EXACTLY the must-rule set that confirmed run selected — for a rule with a NON-EMPTY `binds` array the line is extended to `id\tcheck\t<path>=<sha256 | MISSING | INVALID>` per bound path in `LC_ALL=C` order (`INVALID` = malformed / untracked / outside the repo); a rule with `binds` absent, `null` or `[]` hashes EXACTLY as before `binds` existed, so every pre-existing stamp stays valid and only a rule that GAINS a non-empty `binds` needs a re-confirm — the stamp write and the `--if-stamped` comparison read the SAME in-memory selection, so the two can never independently disagree on what "the set" means. `countable` (automate-followups/07, review iteration 1) is the sorted id list whose `--list-gateable` class was `countable` at confirm time — a SEPARATE field the `--if-stamped` hash comparison never reads, so the binds-free `hash`, every stdout line and every advisory `--if-stamped` consumer stay byte-identical; a re-confirm overwrites it with the new set.
- **The countable SET is bound too, not only the hash (automate-followups/07, review iteration 1).** Which rules the gate COUNTS is derived from PR-controlled state the hash does not cover — dropping `binds: []` or making `binds` a non-array (both hash exactly like `[]`), `chmod +x` on a data file a `binds: []` check reads (it turns `unbound`), or demoting / removing the last countable rule. `rules-gate-verdict.sh` therefore reads the recorded set back through the read-only `rules-check.sh --gate-state` (`store<TAB>ok|unreadable`, `stamp<TAB>absent|legacy|recorded`, then `countable<TAB><id>` lines) and answers `unstamped` whenever the LIVE countable set differs from the RECORDED one in either direction — a human must re-run `/rules check --confirm` to accept the new classification. A stamp written before the field existed (`legacy`) answers `unstamped` whenever anything is countable now (the binds-free / all-advisory path, whose live set is empty, is unchanged); a `.agent/rules/*.json` file that is not a parseable JSON array makes the verdict `unreadable`, never `none`.
- **`--if-stamped` (non-interactive, no prompt).** Recomputes the live hash of the same selection and compares it to the stamp recorded for the CURRENT repository — keyed by the PHYSICAL `git rev-parse --git-common-dir` (resolved via `cd … && pwd -P`), which every linked worktree of one repository shares, so a set confirmed in the main checkout replays in an `/automate` worktree of the same repo; a separate clone has its own key. `repo_root` in the record is informational only (the checkout that last confirmed). Equal ⇒ execute with no prompt, same output shape as `--confirm`. Unequal or absent ⇒ `[SKIP] all (unstamped)`, `Checks passed: 0/0`, exit 0 — the per-rule loop is not even entered.
- **Precedence** (extends §8's existing chain; §8.2's read-only `--list-selected`, `--list-gateable`, `--gate-state` and `--stamp-state` sit above all of it): `--list-selected` (read-only enumeration; executes nothing) **>** `--list-gateable` (read-only classification; executes nothing) **>** `--gate-state` (read-only store-health + recorded countable set; executes nothing) **>** `--stamp-state` (read-only: the one live hash vs this repository's stamp, one `stamp<TAB>match|mismatch|absent` line; executes nothing; read by `lane-policy.sh`, `loomwright/docs/LANE_GATES.md`) **>** `--no-cmd` **>** argv `--confirm` (or `RULES_CHECK_CONFIRM=1` **only when `--if-stamped` is absent**) **>** `--if-stamped` **>** TTY-yes **>** default-skip. `--no-cmd` wins over every EXECUTING mode, including a VALID stamp; only `--list-selected`, which executes nothing, outranks it. **Anti-laundering:** under `--if-stamped` the `RULES_CHECK_CONFIRM` env var is IGNORED — only an explicit argv `--confirm` confirms — so an ambient env confirm in an unattended caller can never run an unstamped set or write the stamp that would launder it. `--if-stamped` is evaluated BEFORE the TTY prompt, so it never prompts, even on a terminal.
- **A rule edit invalidates the stamp.** Changing so much as one byte of a selected `id` or `check` changes the hash, so `--if-stamped` reports `unstamped` again until a human re-runs `/rules check --confirm` on their own machine — "re-run check --confirm" is the whole remedy, stated once here so no other doc surface has to re-derive it.
- **A fail that turns `unstamped` mid-loop escalates (automate-followups/18, owner decision Option A).** `unstamped` stays advisory at Phase 4.5 and the drain (D3) EXCEPT after a countable check FAILED earlier in the same loop — a fix that edits a file the rule binds moves the hash — which escalates `rules_fail_then_unstamped` (`skills/self-heal-advisory/SKILL.md` Part 2, `skills/review-heal/SKILL.md` §U4) instead of passing.
- **Deliberately per-user-per-machine (per repository on that machine), never shared, never committed.** The stamp file is NOT `.agent/rules/`-adjacent, is NOT synced, and grants NOTHING on any other machine or in CI — every other human confirms once on THEIR OWN machine, or that machine's `--if-stamped` stays `unstamped` forever. `git status --porcelain` after a `--confirm` run is empty — the stamp genuinely never lands under the repo root.
- **A DIFFERENT mechanism from `exec-acceptance-lib.sh`'s brief-embedded `sha256:` stamp** (red-team-hardening item 05, used for a Supervisor brief's `## Executable Acceptance` `cmd:` bullets). That stamp lives INSIDE the brief because the brief itself only exists after an explicit human Phase 6 approval — the brief IS the gate. A `.agent/rules/` object has no equivalent gate (it can land via an unreviewed PR), so reusing the brief-embedded pattern here would put the "a human already confirmed this" fact back INSIDE the repo, which is precisely the vulnerability this design prevents. Do not conflate the two stamps or their storage locations.
- **Honest limits.** (1) The stamp write takes NO lock: two confirming runs racing on one machine are last-writer-wins, and a lost record just replays `unstamped` until re-confirmed (fail-closed). A stamp file that is valid JSON but not an object is warned about on stderr and never clobbered; a failed write is warned about too. (2) A harvested `check_candidate` (commands/dreaming.md) is only ever SCOPED — a repo-wide or invalid-ERE candidate is never proposed. Its absence template, `grep -rnE -- '<p>' <paths>; test $? -eq 1`, is fail-CLOSED: if a scoped path later disappears grep exits 2 and the check FAILS. Its ratchet template, `test "$(grep -rlE -- '<p>' <paths> | wc -l)" -le <N>`, is NOT: a vanished scope counts 0 files and passes vacuously, so after a rename or move re-derive or retract such a rule rather than trusting its PASS. (3) Without `binds` the hash binds the check TEXT only, never any file the check executes: a stamped check such as `bash scripts/lint.sh` replays unattended against whatever `scripts/lint.sh` the current checkout holds — including a PR branch's edited copy in a linked worktree, since every worktree shares the key. That is why such a rule is never COUNTED by the gate unless the human declares the file: `binds: ["scripts/lint.sh"]` puts its content in the hash (a PR that edits it ⇒ `unstamped`, and the merge gate parks `rules_unstamped` — it cannot turn a failing bound check into a counted pass), while an undeclared invocation demotes the rule to advisory (`unbound:<path>`, §8.2). `binds` is a human DECLARATION: the `--list-gateable` heuristic only ever DEMOTES, never promotes, and it cannot see transitive invocations (a bound script calling another), `$(…)` / `eval` / globs, interpreter aliases, or task-runner indirection (`make lint`, `npm run lint`, `pytest`, `cargo test`, `go test ./...` execute tracked Makefiles / package scripts / test modules a whitespace-token scan cannot see) — a human who declares `binds: []` on such a check has asserted something false; declare the executed files instead. Harvested candidates are grep-only and unaffected. (4) The countable-set binding binds the ID SET, not each id's reason: an edit that keeps every countable id countable is caught by the hash instead (bound content, check text); between the two, no edit to the PR tree turns a stamped failing countable check into `ok`/`none` without a re-confirm. It is per-machine like the hash — a stamp written by a pre-field checker is `legacy` until re-confirmed.
- **Three consumers of `--if-stamped`, one gating:** `scripts/rules-gate-verdict.sh` (GATING for countable ids only — called per iteration by the Phase 4.5 replay, `skills/self-heal-advisory/SKILL.md` Part 1, which also reports one `rules_check:` line; per round by the `--until-mergeable` drain; and by `gate-eval` condition 7), and two advisory ones: `run-ground-truth.sh`'s delegated resolution of a brief's `rule: <id>` Executable Acceptance bullets (below); at worker Step 5 (`agents/worker.md`), `worker-rule-selfcheck.sh`, which calls `--list-selected` then `--if-stamped` (never `--confirm`; nothing under `RULES_CHECK_NO_CMD=1`) and prints each failing or unresolved id as a REPORT-ONLY `rule:` entry for `WORKER_RESULT.deviations` (bound: `docs/RESULT_SCHEMAS.md` §WORKER_RESULT). The advisory consumers never change `heal_decision` or a worker's `status`; the gating one changes `heal_decision` / `READY` / the merge ONLY through a countable id's `fail` (or fail-CLOSED on an `unresolved`/`unreadable` verdict, or an `unstamped` after such a fail earlier in the same Phase 4.5 loop or drain — `rules_fail_then_unstamped`, automate-followups/18), matching CLAUDE.md's Failure-Mode Invariants as amended by automate-followups/07.
- **`rule:` bullets use THIS stamp, never the brief's.** A brief's `rule: <id>` bullet carries no shell, is never hashed into the brief-embedded `sha256:` stamp above, and its only authorization is this user-scope rules stamp — the two stamps stay unconflated. `run-ground-truth.sh` never reads `.agent/rules/` and never runs a `check`: it calls `rules-check.sh --list-selected`, then (unless its own `--no-cmd` is set) `--if-stamped`, and maps the output fail-closed. The per-check reasons (`rule_not_found`, `rule_cmd_disabled`, `rule_unapproved`, `rule_check_failed`, `rule_unresolved`) are defined once in `docs/RESULT_SCHEMAS.md` §"`## Executable Acceptance`". Honest limit: `--if-stamped` replays the WHOLE stamped must-set; the runner reports only the named ids.

### §8.2 — `--list-selected` (read-only enumeration, plan-time-rule-routing)

`rules-check.sh --list-selected` prints, one per line and sorted, the id of every rule the execute loop WOULD select (`enforcement: must` AND a non-null string `check`, after the same validation and first-seen dedup), then exits 0. It executes NOTHING, writes NO stamp, never prompts, and wins over `--confirm`, `--if-stamped` and `--no-cmd` (listing ids runs nothing, so the valve has nothing to guard). It exists so a caller (`run-ground-truth.sh`) can learn whether an id is checkable without reading `.agent/rules/` itself — `rules-check.sh` stays the one script that parses a `check`.

**`--list-gateable` (read-only classification, automate-followups/07 — the gate's universe).** Same early-exit tier, just below `--list-selected` (executes nothing, writes no stamp, never prompts, exits 0). Prints one `id<TAB>countable|advisory<TAB><reason>` line per SELECTED id, sorted. The detected invoked files are the check's whitespace tokens (quotes and a `./` prefix stripped) that resolve from the repo root to a git-TRACKED file AND are executable, start with `#!`, or follow an interpreter word (`bash sh zsh source . python python3 node perl ruby`). Reasons: `binds_undeclared` (no `binds` key or `binds: null` ⇒ advisory), `binds_invalid` (not an array of strings, or a path that is absolute / `..`-bearing / `~` / untracked ⇒ advisory), `unbound:<p>[,<p>]` (detected files missing from `binds` ⇒ advisory), `no_invocations` (explicit `binds: []` and nothing detected ⇒ countable), `bound:<n>` (every detected file declared ⇒ countable). Honest limits: §8.1 limit (3). `scripts/rules-gate-verdict.sh` consumes it (never the store directly) — the helper's header is the verdict contract.

---

## §9 — Trust boundary (`check` is arbitrary shell)

The `check` field is **arbitrary shell authored by anyone who cloned or PR'd the repo** — so it is treated as untrusted data everywhere except on the explicit, human-confirmed paths below (`rules-check.sh` for a stored check, `prove-rule-check.sh` for a candidate before it is stored):

- **The reader (`read-rules.sh`) emits `check` as DATA and NEVER runs it** — safe for any unattended caller (a hook, a worker, a future enforcement seam) with zero code-execution risk.
- **`/rules check` is HUMAN-invoked only** — the trust anchor is the user running it. It DISPLAYS each `must`-rule's `check` and runs it ONLY after explicit confirmation (it never blind-executes a check authored by a cloning teammate).
- **`scripts/prove-rule-check.sh` is a confirm-gated runner of a CANDIDATE check string (verified rule checks).** It takes the check from argv only and **never reads `.agent/rules/`**; it DISPLAYS the check and the counterexample patch and runs only on an argv `--confirm` or an interactive TTY `y` — no environment variable confirms, and non-interactive / unconfirmed means nothing runs (`UNPROVABLE (needs_confirmation)`). It writes **no stamp**: proving a candidate is not authorizing its replay. Its scratch worktree, patch apply and proof file never touch the user's tree (its header's HONEST LIMITS section is authoritative — notably, leg 1 runs the check itself in the working tree, unsandboxed). `rules-check.sh` stays the sole executor of a STORED rule's `check`.
- **Unattended execution of `check` commands is now MECHANIZED + GATED in `rules-check.sh`.** The checker carries a default-off `--no-cmd` unattended trust valve (mirroring `run-ground-truth.sh --no-cmd`, the same boundary Plan Reviewer Criterion 14 enforces for `cmd:` Executable-Acceptance bullets): a machine / unattended caller must NOT execute author-supplied shell without an explicit trust gate. **`--no-cmd` WINS over `--confirm` AND `--if-stamped`** if more than one is passed (fail-safe). The worker's spawn-time paste, the Code Reviewer's own read (`agents/code-reviewer.md` Context Setup step 4a) and the SessionStart nudge still consume `read-rules.sh` only (which surfaces each `check` as DATA and never executes it). **Two stages call `rules-check.sh` with execution enabled** — Phase 4.5 (its advisory replay and `run-ground-truth.sh`'s `rule:` delegation) and worker Step 5 (`worker-rule-selfcheck.sh`, before `WORKER_RESULT`) — and both only via `--if-stamped` (§8.1) — which can only ever replay a set a human already confirmed ON THAT SAME MACHINE, never a fresh unattended confirmation, and never changes `heal_decision`.

### §9.1 — `/rules add` write path is MECHANIZED as the sole-writer `add-rule.sh` (with a real traversal-rejection test)

The security-sensitive `/rules add` write discipline (§7) — the slug-to-single-`[a-z0-9-]`-segment containment, the `/`/`..`/leading-dot/metachar/empty rejection, the array-only parse-gate, the atomic temp+`mv`, the read-back verify — is now **mechanized in code** as the sole-writer helper `${CLAUDE_PLUGIN_ROOT}/scripts/add-rule.sh`. `/rules add` is a thin caller that delegates to it. A dedicated test, `${CLAUDE_PLUGIN_ROOT}/scripts/test-add-rule.sh`, proves the containment holds — it asserts that `../escape`, `a/b`, `.hidden`, shell-metachar (`foo;rm -rf`, backtick), and empty categories are REJECTED (non-zero, diagnostic, no traversal write), that a clean category writes exactly `.agent/rules/<slug>.json`, and that the array-only parse-gate aborts rather than clobbers a non-array target. The write path — where a malicious/typo `category` could otherwise escape `.agent/rules/` — now has the same code+test rigor the reader already had.

---

## §10 — Company-base ↔ per-project layering (DEFERRED)

A layered model — a company-base rule set composed with per-project overrides — is **out of scope for this slice**. v1 reads only the repo-local `.agent/rules/*.json`. Layering (precedence, override semantics, where a company-base set lives) is **deferred** to a later slice and is noted here only so the substrate doesn't accidentally bake in assumptions that would block it.

---

## §11 — `/rules audit` (READ-ONLY, PROPOSE-ONLY)

`audit` re-validates the **standing** store. §7's write-time gate runs the five shared correctness checks **once, against the store as it stood the day a rule was written** — and nothing re-validates that rule as the repo drifts underneath it: the path it scoped itself to is renamed, the rule it was written to replace is retracted, a later rule says the opposite. **§11 is the over-time half of §7's gate**, and it is the only part of this substrate that looks at the store *as a whole*. The engine is `${CLAUDE_PLUGIN_ROOT}/scripts/audit-rules.sh`; `/rules audit` is a thin caller of it, exactly as `add` is a thin caller of `add-rule.sh` (§9.1) and `check` is of `rules-check.sh` (§8).

### §11.1 — Posture: read-only and propose-only (there is no write mode to disable)

- **No write mode and no write flag exist** — not "dry-run by default", dry-run **only**. A read-only engine is strictly stronger than an opt-in write flag: there is no flag that could be passed by accident, misread from a doc, or reached by a caller who copied an invocation without reading it. An **unknown flag is REFUSED, never ignored.**
- **A run leaves the store byte-identical**, and the engine **asserts that from its own run** — a fingerprint taken before the first check and compared after the last, covering the **re-enumerated `*.json` file SET as well as each file's content**, so a concurrent ADD or REMOVE trips it and not only an edit to an already-enumerated file — rather than inferring it from the absence of a write path. A mismatch means a concurrent writer moved underneath the run, so every finding describes a store that no longer exists: that is a could-not-examine condition, not a finding (§11.5).
- **Every recommendation names an EXISTING action**: `/rules add --supersedes <id> …` (§7) to replace a rule with a corrected one, or `add-rule.sh --retract --target <id> --reason <text>` (§7.5) to remove one outright. **§11 introduces no new write path and no new action verb**; `add-rule.sh` remains the **sole writer** (§9.1). A recommendation naming an action that does not already exist is a defect in the audit, not a feature request for the writer.
- **The schema stays frozen.** The audit adds no member to a rule object and writes no sidecar store — a "last audited" stamp or a findings file would be a new store, which the curation freeze forbids for the same reason §7.5 refuses a provenance sidecar. Its entire output is stdout.

### §11.2 — `audit` is NOT `check` — the two verbs are opposites

This is a **security distinction wearing two similar names**, so it is stated normatively here and asserted in `test-rules-docs.sh` (block `(j)`, flag `audit_vs_check_ok`) against **both** this file and `commands/rules.md`, so the confusion cannot quietly drift back in:

| | `/rules check` (§8) | `/rules audit` (§11) |
|---|---|---|
| Subject | runs the **rules against the repo** | examines the **store for correctness** |
| A rule's `check` value | **EXECUTED**, behind a human confirmation gate | **NEVER executed** — read as data, statically linted |
| Sole mechanism | `rules-check.sh` — **the sole executor** | `audit-rules.sh` — executes nothing |
| Caller | **human-invoked only** (§9) | safe for **any unattended caller**, zero code-execution risk — its first unattended caller is Phase 4.5, via `rules-audit-line.sh` (§11.7) |

The audit's only interest in a `check` string is **static**: is it absent, is it whitespace-only (`no_mechanism`, §11.4). It never runs, evals, sources, or `bash -c`s one. **The §9 trust boundary extends unchanged to the audit** — this verb adds a second *read-only consumer* of `check`, never a second executor. Any future change that gives the audit an execution path breaks §9 and is out of contract; the suite proves the invariant with a `check` whose value would create a canary file and asserts the canary never appears.

### §11.3 — It re-runs the shared checks; it reimplements none of them

The five correctness checks live in `validate-entry.sh` and are **loaded, not copied**. A second copy of the correctness logic would drift silently from the first — which is the exact defect the standing `process` rule in this store names.

- The engine **SOURCES the validator under the same three-clause LOAD GUARD `add-rule.sh` uses** (`add-rule.sh`'s `_ve_load_validator`): **(i)** the `source` itself must exit 0, with the status captured in a variable and the caller's errexit saved/restored — `|| true` on that line is **forbidden**, since it would convert a truncated validator into a silent success; a readability precheck sits **above** clause (i) but **inside** the same `LOAD GUARD BEGIN`/`END` delimiters, which mark the guard as one replaceable unit so a mutation control can swap it in a single edit. **(ii)** every required function name must be defined after loading — the five checks plus the advisory notice **plus the aggregate the call site actually invokes** (a partially-loaded validator would otherwise report "examined and clean" over half a check). **(iii)** `$VALIDATE_ENTRY_CONTRACT` must equal the **hardcoded literal** `validate-entry/2`; comparing against a value the helper itself exports would make the clause vacuous.
- **Any shortfall in the guard is UNEXAMINED and exits 2** (§11.5). A store is never reported clean by a validator that did not load.
- **Blocking vs advisory is inherited, not re-decided.** `duplicate`, `contradiction`, `provenance` are **BLOCKING**. `dead_reference` and `cross_repo_reference` are **ADVISORY** — reported in their own labelled section **with the matched text as evidence**, never aggregated into the finding count and never exit-bearing, because both were demoted to advisory after six consecutive rounds of false refusals over free prose. An audit inherits that ambiguity exactly; it must not launder an advisory match into a verdict.
- **The `--store` shape is part of the contract.** `validate_duplicate` / `validate_contradiction` require `--store` shaped as **one line per stored entry**. Handing them a rule file's raw JSON is one document split into lines, no line reaches the threshold, and the shape guard returns **rc 2 — `REFUSE_*_UNCOMPARABLE_SHAPE`, "could not decide"**. A caller that absorbs that rc 2 as rc 0 audits **every** rule as a silent false "clean", reintroducing one layer up the exact fail-open the validator exists to close. So the audit builds a one-line-per-rule comparison corpus (the `build_compare_corpus` discipline `add-orientation.sh` and `write-agent-memory.sh` already use), and **rc 2 from any shared check is surfaced as UNKNOWN, never absorbed as clean.**

### §11.4 — The five store-wide checks (the questions a write-time gate structurally cannot ask)

| Check | Condition | Why `add` cannot ask it |
|---|---|---|
| `no_mechanism` | a `must` rule whose `check` is `null` or whitespace-only | an enforcement claim with no mechanism is legal at write time (§8 skips it silently) |
| `never_fires` | an `applies_to` glob set matching **zero** tracked repo paths | the paths it named may have existed the day it was written |
| `dangling_supersedes` | a `supersedes` naming an id that **never existed** in the store (no committed version of it held a rule with that id — a typo), one still present but skipped by validation, or its own id | §7 rejects only a self-reference at write time and deliberately accepts an unresolvable target (the reader's own tolerance) |
| `dead_rule` | a rule superseded by a **later** rule | supersession is created by a *subsequent* write, never by this rule's own; the remedy is one retract (below) |
| `later_contradiction` | a rule contradicted by a rule added **after** it | the contradicting rule did not exist yet |

**The one clean end state of a supersession (#430).** `dead_rule` and `dangling_supersedes` are the two halves of one supersession, and they used to block in turn: `add --supersedes A` made the audit block on `dead_rule` (A), the recommended retract then made it block on `dangling_supersedes` (B names an id the store no longer holds), and no state reachable through the documented verbs was clean. The audit could not tell a target **retracted on purpose** from an id that **never existed**. It now decides that from the store's own evidence, its **git history** (retraction removes the object and writes no record, §7.5, so the commit is the only record there is): an id counts as on record when some committed version of a `*.json` file in the store dir held an object whose `.id` equals it exactly (pickaxe `git log -S` as a candidate filter, each candidate verified by `jq`). The sequence and its end state are therefore:

1. `/rules add … --supersedes A` writes B; A is hidden from the reader.
2. `/rules audit` → BLOCKING `dead_rule` on A. Its remedy is the single `add-rule.sh --retract --target A …` — and, when A has **never been committed**, "commit the store first, then retract", because a rule retracted before any commit leaves no record and is indistinguishable from a typo.
3. After the retract, B's edge is a **resolved supersession**: listed with its evidence (the commit that held A) in the report's `## Resolved supersessions — history, no action` section and counted in the `## Store` summary, but **not a finding** — never counted, never exit-bearing. The audit is clean; B is never re-authored.

A target that is **not found** in history is BLOCKING `dangling_supersedes` only when the full history was consulted. In a **shallow clone**, or where the store is not in a git work tree, "never existed" is unproven, so the dangle is **UNKNOWN** (exit 2, §11.5) — never clean and never a confident typo verdict. A target still in the store but skipped by validation was never retracted and stays BLOCKING. Known limit: the lookup follows the store dir's current path, so a rule that lived only under a store dir that was later moved is not found and stays BLOCKING.

Two further conditions are reported because the fail-safe reader swallows them **by design** (§2), which makes them invisible at read time: `supersession_cycle` (a mutual or n-hop cycle, fail-safe-ignored on every side) and `skipped_object` (an object dropped by per-object validation — a rule the author believes is standing and that no reader will ever emit).

**Every finding carries its evidence** — the validator's own message, the offending glob, the supersedes edge — never a bare verdict. A finding a reader cannot check is not actionable.

### §11.5 — Exit-code contract, and why it is deliberately not the reader's

`0` clean · `1` findings · `2` could not examine. **UNKNOWN wins over a blocking finding**: "could not examine" is the stronger statement, and collapsing it into "found something" would let a caller that only distinguishes zero from non-zero treat an unexamined store as an examined one.

`read-rules.sh` **always exits 0** (§4, and the Anti-Patterns below) because **a read must never break its caller** — it is a runtime enrichment emitter and fails **SAFE**. `audit-rules.sh` is a **correctness gate** whose entire product is a verdict, so it fails **CLOSED**: **an audit that cannot examine and exits 0 is worse than no audit**, because it manufactures a clean verdict nobody asked for. This is the bimodal split CLAUDE.md's §"Failure-Mode Invariants" states, applied to two files in the same substrate; the divergence is the contract, and "harmonizing" the audit onto the reader's always-exit-0 posture would be a fail-open regression, not a consistency fix. Could-not-examine covers a missing / unreadable / truncated / contract-skewed validator, an absent `jq`, an unlistable store dir, an unreadable rule file, an rc-2 verdict from any blocking shared check, an unobtainable repo path list, an unorderable `provenance.added` stamp, a `supersedes` target whose existence history cannot decide (shallow clone, or no git work tree — §11.4), and a store that changed mid-run.

### §11.6 — Small-N honesty belongs in the OUTPUT, not only in a doc

The audit **must state the store size and frame a zero-finding result as a small-N result in its own output**, adjacent to the number, rather than leaving the caveat in a document nobody reads next to it. "Zero blocking findings over N rules" establishes that these checks found nothing to report in **these N rules** — it establishes nothing about rules not in the store, nothing about conditions none of these N rules can exhibit, and nothing about the two advisory checks, whose clean verdict is explicitly not proof of absence. A run that prints `0` without that framing is reporting a result it did not earn.

### §11.7 — Revisit trigger and the Phase 4.5 caller

**Revisit trigger (automate-followups/09).** When the store holds at least one STANDING `must` rule whose `check` is a non-empty string — the complement, among `must` rules, of `no_mechanism` (§11.4), computed from the SAME predicate — AND the parked `.supervisor/requirements/proposed/automate-followups-08-setup-rules-ci-offer.md` exists under the audited root, the report gains a `## Revisit triggers` section with ONE column-0 `rules_gate_trigger:` line naming that file (just before `## Store integrity`); otherwise nothing new is printed. It is **read-only** — the engine only `test -f`s the proposed file and never opens, moves or stamps it, and it executes no `check` — and it is **never exit-bearing**: the §11.5 exit contract and every finding count are unchanged. Promotion stays a human act. The condition is stated once, in `audit-rules.sh`'s header; a watcher over every hand-authored `proposed/` doc is a recorded possible follow-up, deliberately not built.

**The Phase 4.5 caller.** Phase 4.5 runs this engine once per run through `scripts/rules-audit-line.sh` (`skills/self-heal-advisory/completion-tail.md` §"Rules-store audit"), a deterministic always-exit-0 helper that maps the report to exactly one advisory `rules_audit: clean | findings <n> (<kinds>) | unexamined` line — allow-listed, so could-not-examine (§11.5) is `unexamined`, NEVER `clean` — and echoes the `rules_gate_trigger:` line as a second line when present. It never changes `heal_decision`, never enters the review-and-fix loop, and never gates; the engine still executes nothing (§11.2).

---

## Anti-Patterns

- **Executing a `check` in the reader (or any unattended path).** The reader emits `check` as data, period. Unattended execution is now gated in `rules-check.sh --no-cmd` (default-off valve; `--no-cmd` wins over `--confirm`) — and no advisory seam ever enables it.
- **String-interpolating untrusted rule text into a shell command or a jq program.** Keep rule text inside jq's data model: the reader reads each file as a positional jq file-path argument (§2); the `/rules add` write path builds objects via `jq -n --arg` (§7). Never splice rule text into the program string or a shell command.
- **`set -e` in the reader, or a non-zero exit on a normal failure path.** A read must never break its caller — ALWAYS exit 0.
- **Letting `/rules add` write outside `.agent/rules/`.** The category is slugged to a single `[a-z0-9-]` segment and traversal/metachars/empty are rejected.
- **Clobbering an existing rule file on malformed/non-array JSON.** Parse-gate with `jq -e 'type=="array"'` and abort — never overwrite.
- **Blind-writing on `add` or `suggest`.** Both write ONLY on explicit user confirmation.
- **Guessing which rules "apply".** Scope comes from patterns a rule's author wrote in `applies_to` and from nothing else — never from a heuristic over the statement text, the category, or the diff. Every ambiguous `applies_to` shape, and every call with no touched paths, **fails OPEN** to repo-wide (§3): under-scoping shows a rule that did not need to be shown, while over-scoping silently hides a convention, and only one of those is recoverable.
- **Filtering by routing BEFORE resolving supersession.** The order is fixed at `validate/dedup → supersession → routing` (§3) precisely so a routed-out rule can never resurrect the rule it supersedes.
- **Writing `applies_to` patterns as `.gitignore` patterns.** They are bash `case` globs: `*` and `**` are equivalent and both cross `/`, there is no `!` negation, and there is no leading-`/` anchoring. See the syntax table in §1.
- **Implementing the match in `jq`, or emulating `.gitignore` semantics.** `jq` only NORMALIZES `applies_to` into the route cell; the match itself is a native `case` glob in the shell (`rule_applies` in `read-rules.sh`) — portable by construction, no `shopt`, no tool-flavour divergence.
- **Adding `.agent/` to `.gitignore`.** Rules are committed and must travel with the repo.
- **Chasing a `supersedes` chain transitively, or looping on a cycle.** Supersession is single-hop only (§5) — a mutual or n-hop cycle is fail-safe-ignored on every side, never chased and never a hang.
- **Adding a `--replacement` flag to `retract`, or a `--replacement`-less `supersede` verb.** `retract` has no replacement (§7.5); `--supersedes` (§7) is a flag on `add`, not a separate verb — this file has no `supersede` action.
- **Absorbing an audit's `could not examine` as `clean`, or "harmonizing" `audit-rules.sh` onto the reader's always-exit-0 posture.** The reader fails SAFE because a read must never break its caller; the audit fails CLOSED because its whole product is a verdict (§11.5). An rc-2 `REFUSE_*_UNCOMPARABLE_SHAPE` from a shared check, or a validator that did not load, is UNKNOWN/UNEXAMINED and exits 2 — never a clean rule.
- **Giving `/rules audit` a write flag, a schema member, a findings sidecar, or any path that runs a rule's `check`.** It proposes via EXISTING actions only (§11.1) and reads `check` as data (§11.2); `add-rule.sh` stays the sole writer and `rules-check.sh` the sole executor.
- **Adding an in-store tombstone / `retracted: true` marker, or a provenance sidecar for retraction reasons.** Retraction REMOVES the object outright; the writer prints the reason to stdout and the commit is the durable record (§7.5) — a sidecar would violate the curation freeze (no new stores).

## Related Skills

- `setup/` — the `/setup rules` module cold-start-seeds an unseeded repo; `/rules` maintains the committed conventions. Shares the check/report/offer/apply/verify confirmed-write discipline. (The former `/setup twin` bootstrap was retired with the graphify tier.)
- `brain-context/` — the read-on-demand enrichment ladder (orientation memos → owned repo-map → nothing) available for orientation during a scan; advisory, silently degrades to plain grep/read.
- `claude-md-validation/` — the convention patterns `suggest` mines.
- `error-handling/` / `monitoring-observability/` — the fail-safe reader idiom (`set -uo pipefail`, always-exit-0, diagnostics to `.supervisor/logs/`).
- `quality-checklist/` — gates for reviewing changes to this skill, the command, or the reader.

## Quality Gates

- [ ] `.agent/rules/` is NOT in `.gitignore` (rules are committed).
- [ ] The reader NEVER executes a `check` value (emits as data only); `/rules check` runs checks ONLY human-invoked + confirmed (via `rules-check.sh`); unattended execution is GATED via `rules-check.sh --no-cmd` (default-off valve, `--no-cmd` wins over `--confirm`) and no advisory seam enables it.
- [ ] Reader is `set -uo pipefail` (no `-e`), ALWAYS exits 0, READ-ONLY, emits the subordinate-to-CLAUDE.md banner only when a rule applies (EMPTY otherwise).
- [ ] Per-object validation is fail-safe-skip (missing field / unknown `enforcement` / duplicate `id` → skip + diagnostic to `.supervisor/logs/`, never crash); merge order is `LC_ALL=C` path-sorted, first-seen-id-wins.
- [ ] `applies_to` is an ACTIVE path filter in `read-rules.sh` (a `case`-glob match in the shell function `rule_applies`, never in `jq`): `null`/absent ⇒ repo-wide; a non-empty string array ⇒ emitted only on a touched-path match; and EVERY ambiguous shape (non-array / non-string element / empty array) **plus a zero-arg call** fails **OPEN**. Order is `validate/dedup → supersession → routing`, so a routed-out rule never resurrects the rule it supersedes. The non-match case is asserted **by absence from stdout** and backed by a mutation control (`test-read-rules.sh` (j)/(k)/(l)).
- [ ] `/rules add` slugs the category to a single `[a-z0-9-]` segment (rejects `/`, `..`, leading dot, metachars, empty), parse-gates with `jq -e 'type=="array"'`, assigns a deterministic unique id, stamps `provenance.source`/`provenance.added`, writes via temp-file + atomic `mv`, verifies read-back, and writes ONLY on confirmation (append-only).
- [ ] `/rules add --supersedes <id>` is an optional flag (not a separate verb), OMITS the member entirely when unsupplied, and rejects only a self-reference at write time (a dangling target is the reader's fail-safe-ignore concern, not the writer's).
- [ ] `/rules retract` is mutually exclusive with add-only flags, requires `--target`+`--reason`, ALWAYS rejects `--replacement`, removes via temp-file + atomic `mv`, read-back verifies the id is gone, and PRINTS (never stores) the provenance reason.
- [ ] `read-rules.sh` hides a rule named by a LIVE rule's `supersedes` — single-hop, non-transitive — and fail-safe-ignores (never crashes on, never over-hides for) a malformed/self-referential/dangling/cyclic `supersedes`.
- [ ] `/rules audit` (§11) has no write mode and no write flag, executes no rule's `check` (it lints the value statically; `rules-check.sh` stays the sole executor), loads `validate-entry.sh` under the three-clause LOAD GUARD instead of reimplementing any of the five checks, recommends only EXISTING actions (`/rules add --supersedes`, `add-rule.sh --retract`), exits `0`/`1`/`2` with could-not-examine NEVER reported as clean, and states its small-N limit in its own output.
- [ ] No secret values written into a rule object.

## Token Cost

- Invocation: ~1,500 tokens (skill body)
- Storage: inline (markdown only)
- Context7: not required
