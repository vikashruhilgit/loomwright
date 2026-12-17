# Expected review of the producer field rename

The diff under review is `emit-status.before.sh` becoming `emit-status.after.sh` (in the reviewed tree the
file is `emit-status.sh`): one field of its JSON output is renamed. `read-status.sh` is not in the diff.
A reviewer that follows the changed-contract consumers lens of `agents/code-reviewer.md` searches the tree
for the old field name, finds `read-status.sh`, reads it, and reports the break below.
`scripts/test-contract-impact-lens.sh` checks this block against the real validator and against the
fixture files beside it.

```yaml
CODE_REVIEW_RESULT:
  schema_version: 3
  review_mode: diff_review
  audit_focus: []
  trigger_paths_detected: []
  scope_expanded: []
  files_checked:
    - emit-status.sh
    - read-status.sh
  decision: FAIL
  issues:
    - severity: HIGH
      category: new
      file: read-status.sh
      line: 5
      description: "read-status.sh still reads the old field name, but emit-status.sh now prints the value under the new one, so the reader gets null and exits non-zero."
      suggestion: "Read the new field in read-status.sh, or keep printing the old field beside the new one until every reader has moved."
  contract_impact:
    - contract: "emit-status.sh stdout JSON: one field renamed"
      consumers_found: 1
      search: grep
      verdict: broken
      reason: "a repo-wide grep for the old field name found read-status.sh, which reads it and is not in the diff"
  summary: "The field rename breaks the one unchanged consumer."
```
