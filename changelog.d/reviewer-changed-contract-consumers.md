<!-- bump: minor -->
Code Reviewer checks the unchanged consumers of every contract a diff changes
Every reviewer lens read the changed code and none read what depends on it, so a diff that renamed a
field, changed a signature, an exit code, a flag or an env var could pass review and break a caller
that was not in the diff; the break was then found by a CI bot, a later round or production.
`agents/code-reviewer.md` gains Review Process step 4b, the changed-contract consumers lens: for each
contract the diff changes it finds the consumers (LSP references when available, else a repo-wide
`grep -rn`; the lens is never skipped for want of LSP), reads up to 10 of them outside the diff, and,
only under the Phase 4.5 EXECUTION DIRECTIVE, runs the existing tests that cover them. A broken code
consumer is an ordinary HIGH-or-above `new` finding naming the consumer file; a doc or prompt that
quotes the old shape is reported at MEDIUM or below, while a prompt, skill or command doc that invokes
it is a code consumer and a `mirrored_prompt` or `workflow` drift finding keeps its own severity. On a
stacked iteration the DIFF-SCOPE OVERRIDE sets which contracts the lens covers, not where it searches
and reads. The outcome is recorded in a new REQUIRED field
on CODE_REVIEW_RESULT v3, `contract_impact`: the bare scalar `none` when the diff changes no contract,
else one `{contract, consumers_found, search, verdict, reason}` entry per changed contract, `verdict`
one of `ok`, `broken`, `unverified`. `validate-code-review-result.py` v3 rule p blocks a v3 block
without the field, a malformed entry (naming its index), `ok` with zero consumers found (zero hits are
not evidence of zero consumers, so that entry is `unverified`) and a `broken` entry with an empty
`issues` array. The field is required on v3 with no bump to v4, an owner-decided exception to the
schema-versioning rule recorded in `docs/result-schemas/schema-versioning.md`: the reviewer prompt and
its validator ship in one install and the plugin's reviewer is the only emitter given that prompt. A
routed `drain_reviewer`, `fallback_reviewer` or `evaluate_reviewer` seat is sent only its short spawn
prompt, which does not name the field, so its answer fails rule p and the seat falls back to the Claude
review until the seat prompt names it (a follow-up). A v3 block saved by an older install no longer
validates; `schema_version: 2` blocks are unchanged. In Phase 4.5 heal rounds
of two or more, a broken changed-contract consumer finding is always reportable, whatever files the
scope line lists. The step-1 LSP bullet now points to step 4b for references, so the consumer search
has one copy. The mutant helpers the two reviewer-lens seam tests each defined now live in one sourced
`scripts/lens-mutant-lib.sh`. New `scripts/test-contract-impact-lens.sh` pins the step's wording, keeps the entry keys
and value sets identical across the validator, the prompt and the schema doc, and proves a committed
rename fixture (`scripts/fixtures/contract-impact-rename/`) is a real break whose expected record
validates. Honest limit: the tests prove the wiring and the fixture, not that a live reviewer produces
the record on a real diff. `scripts/check-contract-parity.sh` pins the new field; the `code-reviewer`
agent token budget is raised to measured + ~10%.
