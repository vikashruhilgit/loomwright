proc-registry reap gives a still-matching process its whole grace before KILL
`_pr_wait_unmatched` set its deadline as `now + grace` on a whole-second clock, so a 1 s grace that began late in
a second could end about 0.05 s after the TERM. A process still handling its TERM was then KILLed. That was the
flaky test-proc-registry.sh AC6 "no longer matches after TERM is NOT KILLed" on PR #1159's suite 3. It was
reproduced with TERM at x.96 and a fixture that reacts in 0.4 s: 5 of 6 were KILLed before the fix and 0 of 6
after. The deadline is now one second later, so the wait lasts at least the grace and less than grace + 1 s. A new
leg, `leg_grace_floor`, starts the wait 0.05 s before a second boundary, and a mutation control removes the floor.
