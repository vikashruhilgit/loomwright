## REVIEW_HEAL_RESULT

```yaml
REVIEW_HEAL_RESULT:
  schema_version: 2
  decision: READY
  iterations: 1
  issues_fixed: 0
  remaining_issues: 0
  pr_url: "https://github.com/acme/widgets/pull/7"
  notified: true
  rounds: 1
  max_rounds: 5
  fix_cycles: 0
  churn_rounds: 0
  repeat_check_failure: false
  unresolved_bot_feedback: false
  postmortem_churn_threshold: 2
  postmortem_dispatched: false
  channels_scanned: [reviews, latestReviews, reviewThreads, issue_comments, check_outputs]
  findings_validated: 0
  findings_dismissed: 1
  checks_waited: [ci, claude-review]
  termination_reason: converged
  reviewed_sha: a1b2c3d4e5f60718293a4b5c6d7e8f9012345678
  claim: skipped_out_of_scope
  severity_floor: HIGH
  rejected_instruction_like: 0
  dismissed:
    - {finding: "widget.sh prints the config path without quoting it", reason: below_fix_floor, source: code_reviewer, severity: LOW, evidence: "severity LOW is below the fix floor MEDIUM"}
  rules_gate: none
```
