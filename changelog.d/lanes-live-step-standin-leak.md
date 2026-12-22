<!-- bump: patch -->
test-automate-lanes no longer leaves four sleep 120 processes behind
Part 17 (live step and PR) started each lane stand-in as `bash -c 'sleep 120; :'`, which forks its sleep, so
every kill reached only the bash and four sleeps outlived the suite under PID 1, failing ci-local's leak gate.
Each stand-in is now one process, a sleep renamed with `exec -a` so its command line still carries the
`_lane-run` match the liveness readers use. A new LV11 leg checks that every stand-in the part killed, and any
child one had, is gone, with a mutation control showing a forking stand-in turns it red. Test-only; no runtime
change.
