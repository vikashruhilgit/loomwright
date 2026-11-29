<!-- bump: minor -->
PR claim 03 — /automate holds the PR claim across an item's drain and gate, and hands a gate-parked PR to the merge bot
In the claim scope (`pr-claim.sh scope` of the checkout's origin prints `in_scope`), `automate-next-step.sh`
resolves the run's one claim holder at PICK, before the run lock, and writes `- claim_holder:` to `## Run Config`
once. Every later call, `--resume` included, reads that line and never regenerates it. An invalid holder, or
`--inline-phases` in a session whose env does not carry the holder, stops `claim_holder_not_in_session` with
nothing written (on a resume with an open PR it first releases the run's claim, only while the run lock is
free). Under fresh phases the driver records `- coordinator_holder: present|absent` instead, and
`absent` withholds the fix-now offer (`fix-now unavailable: holder not in this session`). The driver takes the
claim before the owned drain (RECONCILE's drain route too), the fix-now re-drain and `--merge-parked`'s gate.
Another holder's live claim parks the run-level `claimed`, an unreadable one `claim_unreadable`, and nothing is
spawned; a plain `--resume` takes the claim again and re-enters the drain, or after a READY drain the gate
(`gate-claim`), never a second drain. `--merge-parked` on a run with no recorded holder parks `claim_unreadable`
when the helper refuses the session's holder, never an unclaimed gate. In scope the drain invocations gain `--claim-outer --claim-holder <claim_holder>`. The driver asserts the
claim before `gate-eval`, which runs unchanged with the holder in its env (a body-hash pin keeps `gate_eval()`
byte for byte). After a gate `PARK:` it runs `pr-claim.sh release --parked --reason <reason>`, which hands the PR
to the merge bot, and writes one claim line after the park line. A degraded handover also writes a
`pr_claim_handoff` session-log line. `MERGE` and every other park release the claim plainly. `phase-launch` puts
the run's holder in each phase session's env. `lane-launch` unsets the coordinator's holder and gives each lane
its own, refusing a lane whose holder cannot be resolved. The claim adapter's settings travel by plain
inheritance, and the new `pr-claim.sh seams` query lets core tests read their names without naming a vendor; `pr-claim.sh
probe-url <checkout>` is the one origin rule the driver and the lane launcher share.
Out of scope nothing changes: no claim call runs and the run file is byte-identical. The running-system check
(Validation 2) is recorded as PENDING in `docs/evidence/pr-claim-live.md`, for the owner to run before merge.
