<!-- bump: patch -->
The wait for GitHub's checks no longer says "continue" with 0 seconds left
`wait-for-checks.sh` read the clock once to decide whether its time was up and again to say how much was left. If the last second ran out in between, it printed `CONTINUE … remaining=0`. It now reads the clock once per pass. The test that failed at random because of this is fixed too.
