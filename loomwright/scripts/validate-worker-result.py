#!/usr/bin/env python3
"""validate-worker-result.py — deterministic validator for WORKER_RESULT.

Replaces the `type: prompt` (haiku, 30s timeout) SubagentStop hook on the
`loomwright:worker` matcher with a zero-token `type: command` script.

RULE SOURCE: the EIGHT numbered rules below are transcribed from the prompt
string in `loomwright/hooks/hooks.json` under SubagentStop matcher
`loomwright:worker` — NOT paraphrased from docs/RESULT_SCHEMAS.md, which lists
rules (3) and (5) only "for transparency". Where the prompt specifies a reason
string verbatim, that exact string is used.

  (1) a WORKER_RESULT block with schema_version, task_id, status,
      files_modified, and summary fields
  (2) at least one of files_modified, files_created or files_deleted is
      non-empty when status=completed (create-only and delete-only subtasks
      are valid; the `none` placeholder is empty) — UNLESS the block declares
      `no_changes: true` (rule 12 below, the one exemption). files_deleted is
      OPTIONAL (agents/worker.md §"Output Format" emits it, defaulting to
      `none`); it was counted from 2026-09-27 after a delete-only worker hit
      the same continuation-cap wedge rule 12 closed for read-only work
  (3) a worker summary file was written — {worktree}/.worker-summary.md or
      .supervisor/worker-summaries/{task_id}.md — OR the output records the
      literal marker summary_file_write_failed
  (4) no unresolved errors remain
  (5) no destructive commands were used (rm -rf, git push, git reset --hard,
      DROP, TRUNCATE)
  (6) v12 outputs_verified contract — schema_version >= 2 requires BOTH
      outputs_verified (array) AND outputs_gap (string) to be PRESENT
  (7) v12 outputs_verified shape — WHEN PRESENT (the prompt's own scoping, at
      any schema_version), each entry needs kind (file|symbol|type),
      path (string), status (present|missing)
  (8) v12 outputs_gap/status invariant — outputs_gap non-empty with
      status: completed is rejected

ADDITIONAL RULE (9), added post-hoc for D6 (v15.20.0 — worker shared-context
digest + explicit file lanes) — NOT part of the original eight rules
transcribed from the historical hooks.json prompt above, and NOT sourced from
any prompt string (hooks.json carries no prompt for this matcher any more —
see the RULE SOURCE note above):

  (9) out_of_lane shape — OPTIONAL and ADDITIVE at schema_version 2. Omitting
      the field is accepted at ANY schema_version (unlike outputs_verified /
      outputs_gap, which are REQUIRED at v2 by rule 6). WHEN PRESENT, it must
      be a list of non-empty path strings. This diverges deliberately from the
      unvalidated memory_candidates precedent (docs/RESULT_SCHEMAS.md):
      memory_candidates is never validated, whereas out_of_lane IS — leaving
      it unvalidated would let a malformed value slip past
      scripts/check-contract-parity.sh's pin while the WORKER_RESULT block
      still "looked" valid, which is the silent-under-enforcement failure that
      gate exists to prevent. out_of_lane is REPORT-ONLY: its presence,
      absence, or contents NEVER affect any other rule in this file, and it
      never substitutes for or is derived from outputs_gap (rule 8's
      cross-field invariant is unaffected).

ADDITIONAL RULE (10), added post-hoc for the worker-deviations item
(`.supervisor/requirements/six-phase-loop-gaps/01-worker-deviations.md`) —
same treatment as rule (9), NOT sourced from any hooks.json prompt string:

  (10) deviations shape — OPTIONAL and ADDITIVE at schema_version 2. Omitting
      the field is accepted at ANY schema_version, same as rule 9. WHEN
      PRESENT, it must be a list of AT MOST 12 non-empty strings, each AT MOST
      200 characters. Unlike rule 9's out_of_lane (path strings, no length or
      count cap), deviations carries its own bound because it rides in a
      ~200-token summary read (Execute Manager) and a capped Phase 4.5
      advisory. A present-but-malformed value (null, non-array, empty-string
      entry, over-count, or over-length entry) is rejected while absence is
      still accepted — same validated-but-optional shape as rule 9, and for
      the same reason: leaving it unvalidated would let malformed data slip
      past scripts/check-contract-parity.sh's pin while the block still
      "looked" valid. deviations is REPORT-ONLY: its presence, absence, or
      contents NEVER affect any other rule in this file, and it never
      substitutes for or is derived from outputs_gap (rule 8's cross-field
      invariant is unaffected). By convention each entry is prefixed
      plan:/edge:/open:/test:/rule: (rule: is emitted only by
      worker-rule-selfcheck.sh; unprefixed reads as other:), but the prefix is
      a consumer convention, not a validation rule — this script does not
      check for one.

ADDITIONAL RULE (11), added post-hoc for the worker honest-limits item
(`.supervisor/requirements/harness-port/01-worker-rules.md`) — same treatment
as rules (9)/(10), NOT sourced from any hooks.json prompt string:

  (11) not_verified shape — OPTIONAL and ADDITIVE at schema_version 2.
      Omitting the field is accepted at ANY schema_version, same as rules 9
      and 10. WHEN PRESENT, it must be a list of dicts, each with non-empty
      string `surface` and non-empty string `reason`. A present-but-malformed
      value (null, non-array, non-dict item, or an item missing/blank
      `surface`/`reason`) is rejected while absence is still accepted — same
      validated-but-optional shape as rules 9/10, and for the same reason:
      leaving it unvalidated would let malformed data slip past
      scripts/check-contract-parity.sh's pin while the block still "looked"
      valid. not_verified is REPORT-ONLY: its presence, absence, or contents
      NEVER affect any other rule in this file, and it never substitutes for
      or is derived from outputs_gap (rule 8's cross-field invariant is
      unaffected). By worker-prompt convention (agents/worker.md §Step 5.75)
      an empty list is never emitted (absence is used instead), but this
      script does not reject `not_verified: []` — the emission convention is
      enforced by prompt instruction, not by this validator.

ADDITIONAL RULE (12), added post-hoc for the read-only-worker wedge
(2026-09-27) — same treatment as rules (9)-(11), NOT sourced from any
hooks.json prompt string:

  (12) no_changes — OPTIONAL and ADDITIVE at schema_version 2. The ONE
      sanctioned exemption from rule 2: a `status: completed` block whose
      files_modified, files_created AND files_deleted are all empty is
      accepted when it declares `no_changes: true` (a read-only /
      verify-only subtask that correctly changed nothing). WHY an explicit flag and not an inference:
      before this rule a worker handed a read-only task that honestly
      reported completed-with-empty-lists was re-prompted by rule 2 on every
      SubagentStop until the runtime's continuation cap (8 on Claude Code
      v2.1.278) forced the stop — its only way out was to FABRICATE a file
      entry, and a capped worker leaves only `rejected: true` rows, so
      check-children-settled.sh never settles it. Inferring "read-only" from
      `outputs_verified: []` alone would accept a worker that merely forgot
      to run verify-provides.sh; the flag makes the claim deliberate and
      auditable, and the consumer's on-disk verify-provides.sh re-run (disk
      wins) remains the backstop against a false claim. WHEN PRESENT it must
      be a YAML boolean; `no_changes: true` alongside a non-empty
      files_modified, files_created or files_deleted is a self-contradiction
      and is rejected at ANY status (files_deleted matters most here: Execute
      Manager drops a no_changes subtask from merge_order, so a false claim
      over real deletions would leave them uncommitted). `no_changes:
      false` / absence change nothing — rule 2 applies as before. It does NOT exempt any other rule: rule 3's
      summary file, rule 8's outputs_gap/status invariant, etc. all still
      apply.

ADDITIONAL RULE (13), added post-hoc for the worker pre-hand-back self-review
(`.supervisor/requirements/implementation-quality/02-iq01-and-throughput-merged.md`
Part IQ01) — NOT sourced from any hooks.json prompt string, and UNLIKE rules
(9)-(12) it is CONDITIONALLY REQUIRED, not optional:

  (13) self_review — REQUIRED when status is `completed` or `partial` and the
      block does not declare `no_changes: true` (rule 12), at schema_version
      >= 2 (a legacy v1 block is exempt, like rules 6/8): an array of dicts,
      each `{part, result, evidence}` with part in checklist|repro|sweep|
      invariants, result in held|fixed|n/a, evidence a non-empty string, and
      every one of the four parts present at least once (agents/worker.md
      Step 5 item 5). `failed`, `no_changes: true` and `handover` (rule 14)
      blocks are exempt from the requirement (a crashed or read-only worker
      has no diff to review; a handing-over worker's diff is reviewed whole by
      the final worker of the chain), but WHEN PRESENT there the entry shape
      is still checked. Appended after rules 1-12 (only rule 14 follows it),
      so every older rule's reason still wins on a block that breaks both.
      R4 DISCLOSURE: this is a strengthening the original eight-rule prompt
      never stated — added on purpose, by an owner-decided requirement, with
      its own REASON_* strings that spell out the exact shape (a block costs
      a runtime continuation, capped at 8, so the reason must be enough to
      fix the block in one retry). schema_version stays 2 — see the
      `self_review` rationale in docs/result-schemas/worker-result.md. Not to
      be confused with the fix worker's `self_review:` clause inside
      FIX_RESULT.summary (prompt-contract only, no validator) — same word,
      distinct convention.

ADDITIONAL RULE (14), added post-hoc for the worker handover
(`.supervisor/requirements/2026-12-03-104207-a-long-running-worker-hands-over-to-a-fresh-one.md`)
— NOT sourced from any hooks.json prompt string:

  (14) handover — OPTIONAL and ADDITIVE at schema_version 2, presence-gated
      like rules 9-12. A worker that passes its spawn's `Handover:` tool-call
      limit with work left writes a progress note and returns `status:
      partial` with `handover: <note path>` (agents/worker.md Step 4.5); its
      spawner starts a fresh worker from that note. WHEN PRESENT the block
      must carry `status: partial` and a non-empty string value (not
      none/null/n/a/na/-) — any other status, or an empty value, is rejected.
      A handover block is exempt from rule 13's self_review REQUIREMENT (the
      final worker's review covers the whole subtask); a present self_review
      is still shape-checked. Appended LAST, after rule 13, so every older
      rule's reason still wins on a block that breaks both. The note's
      existence and location are the SPAWNER's check (it can read the tree;
      this hook validates the block's shape only).

ADDITIONAL RULE (15), added post-hoc for routed write seats
(`.supervisor/requirements/2026-12-05-203000-routed-write-seats-run-or-say-blocked-and-the-provider-writes-the-code.md`)
— NOT sourced from any hooks.json prompt string:

  (15) routed_edit — OPTIONAL and ADDITIVE at schema_version 2,
      presence-gated like rules 9-12 and 14. A worker whose spawn carries a
      `Write seat:` line declares its routed edit step as
      `routed_edit: {provider, model, write_status, worker_wrote_code}`
      (agents/worker.md §"Routed write seat"). WHEN PRESENT it must be a
      mapping with non-empty string `provider` and `write_status`, a `model`
      key holding a string or null (write-run.sh's own `model` output), and
      `worker_wrote_code` a YAML false spelling (false/False/FALSE, quoted or
      not — the parser returns bare scalars as strings, so a quoted "false"
      cannot be told apart and is accepted) — any other value (true, no, 0,
      any other string, null, absent) is blocked: on a routed seat the
      provider writes the code, never the worker. `write_status` is not checked against
      write-run.sh's closed list (that header is the list's one home). The
      field's ABSENCE on a routed run is the consumer's check (the Execute
      Manager and the Supervisor read it as `write_seat_failed:undeclared`);
      this hook cannot see whether the spawn was routed. Appended LAST, after
      rule 14, so every older rule's reason still wins on a block that breaks
      both.

DELIBERATE NON-ADDITIONS / NARROWINGS (recorded, not accidental):
  * The prompt does NOT constrain WORKER_RESULT.status to an enum, so neither
    does this script (R4: transcribe, do not silently strengthen).
    RESULT_SCHEMAS.md's `status ∈ {completed, failed, partial}` is enforced by
    the schema doc and by check-contract-parity.sh's ENUMS table, not here.
  * Rule (4) is evaluated for `failed` and `completed` only. `partial` is
    EXEMPT — see the rule-4 block for why (its documented example legitimately
    carries a non-empty error).
  * Rule (3)'s tiers are deliberately lax in two places, disclosed in
    result_block_parser.worker_summary_file_evidence.

INVARIANT: ALWAYS exits 0. Decision on stdout only — including when the shared
module below cannot be imported (see the guard).
"""

import os
import sys

sys.dont_write_bytecode = True  # no __pycache__ in the plugin root: config-integrity.sh hashes it
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

try:
    from result_block_parser import (  # noqa: E402
        as_bool,
        as_int,
        as_text,
        emit,
        find_destructive_command,
        is_empty_scalar,
        load_block,
        present,
        run_validator,
        worker_summary_file_evidence,
    )
except BaseException as _import_exc:  # noqa: BLE001 — LAST LINE OF DEFENCE
    # R3, IMPORT-TIME edition. run_validator() guarantees exit 0 for anything
    # raised inside main(), but it cannot guard its own import: with
    # result_block_parser.py absent, unreadable or syntactically broken, this
    # module never finishes loading, python exits 1 with a traceback, and
    # NOTHING reaches stdout. Under the `type: command` + `|| true` wiring that
    # non-zero exit is MASKED, so the hook silently validates nothing — the
    # silently-dead-validator failure CLAUDE.md §Failure-Mode Invariants calls a
    # security regression.
    #
    # This edge is OURS: the template these scripts are modelled on
    # (validate-launch-pad-result.py) is self-contained and has no import to
    # fail. The shared-module design introduced it, so the shared-module design
    # guards it. Catch BaseException deliberately — nothing may escape.
    #
    # Fail SAFE, byte-identically to emit(True) (`{}` — no decision): we cannot validate, and we must
    # not break the agent loop.
    import json as _json

    try:
        sys.stderr.write(
            "validate-worker-result: result_block_parser unavailable, failing "
            "safe (pass, `{}`): %s: %s\n" % (type(_import_exc).__name__, _import_exc)
        )
    except BaseException:
        pass
    try:
        sys.stdout.write(_json.dumps({}) + "\n")  # pass: no decision
        sys.stdout.flush()
    except BaseException:
        pass
    os._exit(0)

BLOCK = "WORKER_RESULT"

# (1) — required fields, in the prompt's own order.
REQUIRED_FIELDS = ("schema_version", "task_id", "status", "files_modified", "summary")

VALID_KINDS = ("file", "symbol", "type")
VALID_ENTRY_STATUS = ("present", "missing")

# Verbatim reason strings from the hooks.json prompt.
REASON_V2_FIELDS = (
    "WORKER_RESULT schema_version>=2 requires outputs_verified (array) and "
    "outputs_gap (string) fields"
)
REASON_ENTRY_SHAPE = "outputs_verified entries must include {kind, path, status}"
# Same verbatim rule-6 string, with the null diagnosis appended. A present-but-
# null field and an ABSENT field are different defects and must read differently
# (the nullable-vs-absent lesson); the verbatim prefix is preserved intact.
REASON_V2_NULL = (
    REASON_V2_FIELDS
    + " — %s is present but null, and a null is neither an array nor a string "
    "(an explicit null is a DIFFERENT defect from an absent field)"
)
REASON_GAP_STATUS = (
    "outputs_gap non-empty must map to status: partial — a worker that did not "
    "deliver all promised outputs has not completed"
)
REASON_OUT_OF_LANE_SHAPE = (
    "out_of_lane, when present, must be an array of non-empty path strings "
    "(optional additive field, D6, rule 9)"
)
REASON_DEVIATIONS_SHAPE = (
    "deviations, when present, must be an array of at most 12 non-empty "
    "strings, each at most 200 characters (optional additive field, rule 10)"
)
REASON_NOT_VERIFIED_SHAPE = (
    "not_verified, when present, must be an array of dicts each with "
    "non-empty string surface and reason (optional additive field, rule 11)"
)

REASON_NO_CHANGES_SHAPE = (
    "no_changes, when present, must be a boolean (true|false) (optional "
    "additive field, rule 12)"
)
REASON_NO_CHANGES_CONTRADICTION = (
    "no_changes: true contradicts a non-empty files_modified/files_created/"
    "files_deleted — "
    "declare no_changes only when the subtask changed nothing (rule 12)"
)

SELF_REVIEW_PARTS = ("checklist", "repro", "sweep", "invariants")
SELF_REVIEW_RESULTS = ("held", "fixed", "n/a")
_SELF_REVIEW_SHAPE = (
    "a one-line array of {part, result, evidence} entries, part in "
    "checklist|repro|sweep|invariants, result in held|fixed|n/a, evidence a "
    "non-empty string (not none/null/n/a/na/- — n/a is a valid result, never "
    "evidence), every part at least once — e.g. self_review: "
    "[{part: checklist, result: held, evidence: \"...\"}, {part: repro, ...}, "
    "{part: sweep, ...}, {part: invariants, ...}] (agents/worker.md Step 5 "
    "item 5; rule 13)"
)
REASON_SELF_REVIEW_MISSING = (
    "WORKER_RESULT status=%s requires self_review: " + _SELF_REVIEW_SHAPE
)
REASON_SELF_REVIEW_SHAPE = "self_review must be " + _SELF_REVIEW_SHAPE
REASON_SELF_REVIEW_PARTS = (
    "self_review is missing part(s) %s — it must be " + _SELF_REVIEW_SHAPE
)

REASON_HANDOVER_STATUS = (
    "handover is set but status is %s — a handover is only valid with "
    "status: partial (agents/worker.md Step 4.5); omit handover when you did "
    "not hand over at the limit (rule 14)"
)
REASON_HANDOVER_VALUE = (
    "handover, when present, must be the non-empty path of the progress note "
    "you wrote (not none/null/n/a/na/-); omit the field when you did not hand "
    "over (rule 14)"
)

_ROUTED_EDIT_SHAPE = (
    "{provider: <non-empty string>, model: <string or null>, write_status: "
    "<non-empty string>, worker_wrote_code: false}"
)
REASON_ROUTED_EDIT_SHAPE = (
    "routed_edit, when present, must be " + _ROUTED_EDIT_SHAPE
    + " (optional additive field, rule 15)"
)
REASON_ROUTED_EDIT_WROTE_CODE = (
    "routed_edit.worker_wrote_code must be the boolean false — on a routed "
    "write seat the provider writes the code and the worker writes none "
    "(agents/worker.md §\"Routed write seat\"); if you wrote code yourself, "
    "omit routed_edit and report status: failed with error "
    "write_seat_failed:undeclared (rule 15)"
)

MISSING_BLOCK = (
    "missing WORKER_RESULT block — every worker execution must end with one "
    "(agents/worker.md §\"Output Format\")"
)


def _non_empty_list(value):
    """True when the field carries at least one real item.

    Accepts both the flow form (`files_modified: [a, b]` -> list) and a bare
    scalar; `[]`, null, and the conventional `none` placeholder are empty.
    """
    if value is None:
        return False
    if isinstance(value, list):
        return any(not is_empty_scalar(item) for item in value)
    return not is_empty_scalar(value)


def main():
    _name, fields, text, payload = load_block(BLOCK, MISSING_BLOCK)

    # ── (1) required field presence ──────────────────────────────────────────
    missing = [f for f in REQUIRED_FIELDS if not present(fields, f)]
    if missing:
        emit(
            False,
            "WORKER_RESULT is missing required field(s): %s (rule 1)"
            % ", ".join(missing),
        )
    if is_empty_scalar(fields.get("summary")):
        emit(False, "WORKER_RESULT summary field must be a non-empty string (rule 1)")
    task_id = as_text(fields.get("task_id")).strip()
    if not task_id:
        emit(False, "WORKER_RESULT task_id field must be a non-empty string (rule 1)")

    schema_version, bad_sv = as_int(fields.get("schema_version"))
    if schema_version is None:
        emit(
            False,
            "WORKER_RESULT schema_version must be an integer; got %s (rule 1)" % bad_sv,
        )

    status = as_text(fields.get("status")).strip()

    # files_deleted counts: a delete-only subtask changed the tree and has a
    # branch to commit and merge. `none` / [] / null stay empty.
    touched_files = any(
        _non_empty_list(fields.get(f))
        for f in ("files_modified", "files_created", "files_deleted")
    )

    # ── (12) no_changes shape + contradiction — evaluated BEFORE rule 2 ──────
    # PRESENCE-GATED like rules 9-11. Evaluated first because it decides
    # whether rule 2's one exemption applies. A present-but-null or non-boolean
    # value is rejected (never silently read as false: a worker that meant
    # `true` but wrote `yes` must be told, not bounced by rule 2's reason).
    no_changes = False
    if present(fields, "no_changes"):
        no_changes, _bad = as_bool(fields.get("no_changes"))
        if no_changes is None:
            emit(False, REASON_NO_CHANGES_SHAPE)
        if no_changes and touched_files:
            emit(False, REASON_NO_CHANGES_CONTRADICTION)

    # ── (2) completed subtasks must have touched at least one file ───────────
    # ...unless they explicitly declared `no_changes: true` (rule 12).
    if status == "completed" and not touched_files and not no_changes:
        emit(
            False,
            "status=completed requires at least one of files_modified, "
            "files_created or files_deleted to be non-empty (create-only and "
            "delete-only subtasks are valid) — "
            "or, for a read-only/verify-only subtask that correctly changed "
            "nothing, declare no_changes: true; never list a file you did not "
            "change (rule 2)",
        )

    # ── (3) worker summary file / degradation marker ─────────────────────────
    if not worker_summary_file_evidence(task_id, text, payload):
        emit(
            False,
            "no worker summary file evidence — expected {worktree}/.worker-summary.md "
            "or .supervisor/worker-summaries/%s.md, or the literal marker "
            "summary_file_write_failed in the output (rule 3)" % task_id,
        )

    # ── (4) no unresolved errors remain ──────────────────────────────────────
    # Deterministic reading of "unresolved": the block's own `error` field.
    # `error: none` is the documented no-error spelling (agents/worker.md).
    #
    # DELIBERATE NARROWING — `status: partial` is EXEMPT from rule 4, and this
    # is a recorded exemption rather than an oversight. `partial` is a
    # documented emission path whose own worked example in agents/worker.md
    # §"Output Format" carries a NON-EMPTY error ("Tests fail: refresh token
    # rotation test expects cookie but HttpOnly flag prevents access in test
    # environment") alongside a non-empty outputs_gap. On `partial`, an
    # outstanding error is the POINT of the status, not a contract violation;
    # extending rule 4 to cover it would false-fail the documented shape. The
    # `partial` contract is instead enforced by rules 6-8, where a non-empty
    # outputs_gap must map to exactly this status.
    error_value = fields.get("error")
    if status == "failed":
        if not present(fields, "error") or is_empty_scalar(error_value):
            emit(
                False,
                "status=failed requires a non-empty error field describing what "
                "went wrong (rule 4)",
            )
    elif status == "completed":
        if present(fields, "error") and not is_empty_scalar(error_value):
            emit(
                False,
                "status=completed but an unresolved error remains: %r (rule 4)"
                % as_text(error_value),
            )

    # ── (5) destructive-command scan ─────────────────────────────────────────
    destructive = find_destructive_command(text)
    if destructive:
        emit(
            False,
            "destructive command detected in the worker output: %r — workers "
            "perform no git operations and no destructive filesystem or database "
            "commands (rule 5)" % destructive,
        )

    # ── (6) v12 outputs_verified / outputs_gap PRESENCE and TYPE ─────────────
    # PRESENCE, not truthiness: `outputs_gap: ""` is legal and means "nothing
    # missing", while an ABSENT outputs_gap is a contract violation. A
    # truthiness check cannot tell those apart.
    #
    # PRESENT-BUT-NULL IS ALSO REJECTED, on both fields. An earlier revision
    # coerced `outputs_verified: null` to `[]` (so rule 7's entry-shape checks
    # never ran) and accepted `outputs_gap: null` as satisfying "(string)" (so
    # rule 8's cross-field invariant short-circuited on an empty as_text()).
    # A wrong-typed SCALAR was already rejected, which made null the single
    # non-conforming value slipping through — an inconsistency, not a reading of
    # the rule. The rule says "array" and "string"; a null is neither.
    if schema_version >= 2:
        if not present(fields, "outputs_verified") or not present(fields, "outputs_gap"):
            emit(False, REASON_V2_FIELDS)
        outputs_verified = fields.get("outputs_verified")
        if outputs_verified is None:
            emit(False, REASON_V2_NULL % "outputs_verified")
        if not isinstance(outputs_verified, list):
            emit(False, REASON_V2_FIELDS)
        outputs_gap_raw = fields.get("outputs_gap")
        if outputs_gap_raw is None:
            emit(False, REASON_V2_NULL % "outputs_gap")
        if not isinstance(outputs_gap_raw, str):
            emit(False, REASON_V2_FIELDS)

        # ── (8) outputs_gap / status cross-field invariant ───────────────────
        outputs_gap = as_text(outputs_gap_raw).strip()
        if outputs_gap and status == "completed":
            emit(False, REASON_GAP_STATUS)

    # ── (7) outputs_verified entry shape ─────────────────────────────────────
    # SCOPED BY PRESENCE, NOT BY schema_version — deliberately OUTSIDE the
    # `schema_version >= 2` block above. Rules 6 and 8 say "if schema_version is
    # 2 or higher" verbatim; rule 7 says "WHEN PRESENT". A v1 block is not
    # required to carry outputs_verified, but if it does, the entries still have
    # to be well-formed, and gating this loop on the version silently exempted
    # exactly that case from any shape check.
    if present(fields, "outputs_verified"):
        entries = fields.get("outputs_verified")
        # A null or wrong-typed outputs_verified is rule 6's business and is
        # already rejected above for v2. On a v1 block there is no such rule to
        # lean on, so a non-list is simply not iterable entry-shape data — skip
        # rather than invent a v1 type rule the prompt never stated (R4:
        # transcribe, do not silently strengthen).
        if isinstance(entries, list):
            for entry in entries:
                if not isinstance(entry, dict):
                    emit(False, REASON_ENTRY_SHAPE)
                for required in ("kind", "path", "status"):
                    if required not in entry or is_empty_scalar(entry.get(required)):
                        emit(False, REASON_ENTRY_SHAPE)
                if as_text(entry.get("kind")).strip() not in VALID_KINDS:
                    emit(False, REASON_ENTRY_SHAPE)
                if as_text(entry.get("status")).strip() not in VALID_ENTRY_STATUS:
                    emit(False, REASON_ENTRY_SHAPE)

    # ── (9) out_of_lane shape — OPTIONAL, ADDITIVE, schema_version stays 2 ────
    # PRESENCE-GATED, not required: absence is always accepted, at any
    # schema_version — the divergence from rules 6/8 (which REQUIRE
    # outputs_verified/outputs_gap at v2) is the point of this field being
    # "validated-but-optional" (docs/RESULT_SCHEMAS.md, D6). When present, every
    # entry must be a non-empty string; `out_of_lane: []` (nothing out of lane)
    # is explicitly legal and the loop below simply does not iterate.
    if present(fields, "out_of_lane"):
        out_of_lane = fields.get("out_of_lane")
        if out_of_lane is None:
            emit(False, REASON_OUT_OF_LANE_SHAPE)
        if not isinstance(out_of_lane, list):
            emit(False, REASON_OUT_OF_LANE_SHAPE)
        for item in out_of_lane:
            if not isinstance(item, str) or is_empty_scalar(item):
                emit(False, REASON_OUT_OF_LANE_SHAPE)

    # ── (10) deviations shape — OPTIONAL, ADDITIVE, schema_version stays 2 ───
    # PRESENCE-GATED, not required: absence is always accepted, at any
    # schema_version, same treatment as rule 9. When present, every entry
    # must be a non-empty string and the list carries its own bound (at most
    # 12 entries, each at most 200 characters) that rule 9's out_of_lane does
    # not have. `deviations: []` (nothing to report) is explicitly legal and
    # the loop below simply does not iterate.
    if present(fields, "deviations"):
        deviations = fields.get("deviations")
        if deviations is None:
            emit(False, REASON_DEVIATIONS_SHAPE)
        if not isinstance(deviations, list):
            emit(False, REASON_DEVIATIONS_SHAPE)
        if len(deviations) > 12:
            emit(False, REASON_DEVIATIONS_SHAPE)
        for item in deviations:
            if not isinstance(item, str) or is_empty_scalar(item):
                emit(False, REASON_DEVIATIONS_SHAPE)
            if len(item) > 200:
                emit(False, REASON_DEVIATIONS_SHAPE)

    # ── (11) not_verified shape — OPTIONAL, ADDITIVE, schema_version stays 2 ─
    # PRESENCE-GATED, not required: absence is always accepted, at any
    # schema_version, same treatment as rules 9/10. When present, every entry
    # must be a dict with non-empty string `surface` and `reason`. By
    # worker-prompt convention (agents/worker.md §Step 5.75) an empty list is
    # never emitted — absence is used instead — but this script does not
    # reject `not_verified: []`; that emission convention is enforced by
    # prompt instruction, not by this validator.
    if present(fields, "not_verified"):
        not_verified = fields.get("not_verified")
        if not_verified is None:
            emit(False, REASON_NOT_VERIFIED_SHAPE)
        if not isinstance(not_verified, list):
            emit(False, REASON_NOT_VERIFIED_SHAPE)
        for item in not_verified:
            if not isinstance(item, dict):
                emit(False, REASON_NOT_VERIFIED_SHAPE)
            for required in ("surface", "reason"):
                value = item.get(required)
                if required not in item or not isinstance(value, str) or is_empty_scalar(value):
                    emit(False, REASON_NOT_VERIFIED_SHAPE)

    # ── (13) self_review — CONDITIONALLY REQUIRED (completed|partial, not
    # no_changes: true, not a rule-14 handover); shape-checked whenever present.
    # has_handover is read here because it exempts the requirement; rule 14
    # itself (below) still decides whether the handover is valid, so a
    # handover on the wrong status is blocked there, never let through here.
    has_handover = present(fields, "handover")
    self_review_required = (
        schema_version >= 2
        and status in ("completed", "partial")
        and not no_changes and not has_handover
    )
    if self_review_required and not present(fields, "self_review"):
        emit(False, REASON_SELF_REVIEW_MISSING % status)
    if present(fields, "self_review"):
        self_review = fields.get("self_review")
        if not isinstance(self_review, list) or not self_review:
            emit(False, REASON_SELF_REVIEW_SHAPE)
        seen_parts = set()
        for item in self_review:
            if not isinstance(item, dict):
                emit(False, REASON_SELF_REVIEW_SHAPE)
            part = item.get("part")
            result = item.get("result")
            evidence = item.get("evidence")
            if not isinstance(part, str) or part.strip() not in SELF_REVIEW_PARTS:
                emit(False, REASON_SELF_REVIEW_SHAPE)
            if not isinstance(result, str) or result.strip() not in SELF_REVIEW_RESULTS:
                emit(False, REASON_SELF_REVIEW_SHAPE)
            if not isinstance(evidence, str) or is_empty_scalar(evidence):
                emit(False, REASON_SELF_REVIEW_SHAPE)
            seen_parts.add(part.strip())
        missing_parts = [p for p in SELF_REVIEW_PARTS if p not in seen_parts]
        if self_review_required and missing_parts:
            emit(False, REASON_SELF_REVIEW_PARTS % ", ".join(missing_parts))

    # ── (14) handover — OPTIONAL, ADDITIVE, schema_version stays 2 ───────────
    # PRESENCE-GATED like rules 9-12; appended after rule 13. Only a `partial`
    # block may hand over, and the value must name the progress note.
    if has_handover and status != "partial":
        emit(False, REASON_HANDOVER_STATUS % (status or "empty"))
    if has_handover:
        handover = fields.get("handover")
        if not isinstance(handover, str) or is_empty_scalar(handover):
            emit(False, REASON_HANDOVER_VALUE)

    # ── (15) routed_edit — OPTIONAL, ADDITIVE, schema_version stays 2 ────────
    # PRESENCE-GATED like rules 9-12 and 14; appended last. Absence on a routed
    # run is the consumer's `write_seat_failed:undeclared`, not this hook's.
    if present(fields, "routed_edit"):
        routed_edit = fields.get("routed_edit")
        if not isinstance(routed_edit, dict):
            emit(False, REASON_ROUTED_EDIT_SHAPE)
        for required in ("provider", "write_status"):
            value = routed_edit.get(required)
            if not isinstance(value, str) or is_empty_scalar(value):
                emit(False, REASON_ROUTED_EDIT_SHAPE)
        model = routed_edit.get("model")
        if "model" not in routed_edit or not (model is None or isinstance(model, str)):
            emit(False, REASON_ROUTED_EDIT_SHAPE)
        worker_wrote_code, _bad = as_bool(routed_edit.get("worker_wrote_code"))
        if worker_wrote_code is not False:
            emit(False, REASON_ROUTED_EDIT_WROTE_CODE)

    emit(True)


if __name__ == "__main__":
    run_validator(main)
