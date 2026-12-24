# Evidence — the risk classifier's class-(a) content rules match whole words, not letters inside other words

Brief: `.supervisor/jobs/in-progress/2026-12-24-risk-classifier-whole-word-content.md` (Validation 1). Requirement:
`.supervisor/requirements/archive-gaps-2026-12-21/2026-12-21-231601-risk-classifier-content-rules-match-whole-words-not-letters-inside-words.md`.
Branch `feature/risk-classifier-whole-word-content`, base `c9a13ca8`. Captured 2026-12-24 on macOS (Darwin 25.6.0), with
both the PATH `bash` (5.3) and `/bin/bash` (3.2.57) giving the same output.

**Status in one line:** PR #1068 (base `abb03cfd`, squash-merge commit `1f17b338`, whose tree equals the PR head)
read high-risk only because one schema version-history line says "Authority"; after the change it reads
`high_risk: false` with no `content: … matched *auth*` reason. Paths, sizes and the other classes are unchanged.

## Command

Run from the repository root:

```
bash loomwright/scripts/classify-risk.sh abb03cfd 1f17b338
```

## Before (base `c9a13ca8`, the substring content rule)

Captured by Launch Pad at base `c9a13ca8`, and reproduced by the worker on the unchanged script before the first edit:

```
{"high_risk":true,"reasons":["content: 1 changed line(s) matched *auth*"],"changed_files":13,"changed_lines":337,"source":"classify-risk.sh"}
```

The one matching changed line is a schema version-history entry added to
`loomwright/docs/result-schemas/schema-versioning.md`. Its only `auth` letters are in the word "Authority" (the
sentence "Authority: `result-schemas/status-line-json.md`."). No line of the diff names a credential.

## After (this branch, the whole-word content rule)

```
{"high_risk":false,"reasons":[],"changed_files":13,"changed_lines":337,"source":"classify-risk.sh"}
```

`changed_files` and `changed_lines` are identical: only the content match changed. After normalization
(camelCase split, lowercased, every byte outside `a-z` a space) "Authority" is the word `authority`, which is none of
the `*auth*` forms (`auth`, `auths`, `authn`, `authz`, `authenticat*`, `authoriz*`, `authoris*`, `oauth`,
`unauthoriz*`, `unauthenticat*`, `unauthoris*`), so the line no longer counts. The forms are read from `CONTENT_WORD_FORMS` in
`loomwright/scripts/classify-risk.sh`, and `classify-risk.sh --kind-table` prints them.

## What pins it

`bash loomwright/scripts/test-classify-risk.sh` section Q: a MUST / MUST-NOT table with one fixture per token on
`src/app/handler.ts`, a changelog "Authority" case, `AUTH_TOKEN` on `changelog.d/` and `docs/evidence/` lines (still
matched — no path skips content), and the unchanged path, project `content[]` and class (b) substring rules. Each
`## Pin mutations` row of the brief is wired as an in-suite mutation control (QM1–QM17, plus H for the content
branch), and QM18 / QM19 do the same for the British forms `authoris*` / `unauthoris*`, and
QM20–QM33 for every remaining form in `CONTENT_WORD_FORMS`; each one turns its named
rows red. O1a's replay of the #1267 live case drops exactly its two prose
"Protocol authority" `*auth*` hits and keeps the 5 `*token*` hits.

## Limits

The whole-word rule no longer counts lower-case joined names (`csrftoken`, `accesstoken`, `authtoken`, `apitoken`),
suffixed forms that are not listed (`tokenizer`, `tokenized`) or unlisted prefixes (`preauth`, `reauthenticate`)
in changed lines. That is the accepted trade-off of the owner decision of 2026-12-21. Every path rule is unchanged, so
a file under an `*auth*`, `*secret*` or `*token*` path still parks. The `--owner-policy` keyword count stays a
substring match; it only adds a reason to a path that already parks. These limits are also listed in the script's
header HONEST LIMITS.
