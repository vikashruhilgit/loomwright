## REVIEW_HEAL_RESULT

```yaml
REVIEW_HEAL_RESULT:
  schema_version: 2
  decision: ESCALATED
  iterations: 0
  issues_fixed: 0
  remaining_issues: 0
  pr_url: "https://github.com/acme/widgets/pull/7"
  notified: true
  rounds: 0
  max_rounds: 5
  fix_cycles: 0
  churn_rounds: 0
  repeat_check_failure: false
  unresolved_bot_feedback: false
  postmortem_churn_threshold: 2
  postmortem_dispatched: false
  findings_validated: 0
  findings_dismissed: 0
  termination_reason: claim_unreadable
  claim: unreadable
  severity_floor: HIGH
  rejected_instruction_like: 0
  escalation_cause: network
  escalation_check: "pr-claim.sh take"
  escalation_run_id: null
  escalation_attempt: null
  escalation_sha: null
  escalation_error: "claim_unreadable — pr-claim.sh take exit 12: unreadable reason=gh: HTTP 502 (fail CLOSED: never an unclaimed drain)"
```
