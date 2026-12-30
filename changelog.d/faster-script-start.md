<!-- bump: patch -->
The /automate helper scripts start more than twice as fast
`automate-helpers.sh`, `automate-lanes.sh`, `automate-trail.sh`, `meta-sync.sh` and `setup-memory.sh` load their parts one file at a time, and started two extra processes for each file just to work out their own folder. They now do that in the shell itself. On a Mac one helper start went from 51 to 21 ms, and a run calls the helper many times.
