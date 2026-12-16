<!-- bump: patch -->
A loop-inventory id collision in a wave tree fails local CI in seconds, not after the full suite
New early-marked self-test `loomwright/scripts/test-loop-inventory-tree.sh` runs the loop-inventory checker
(`test-loop-inventory.sh --root`, under 1 s) on the real tree in `scripts/ci-local.sh`'s early phase, so
wave-build, which runs ci-local on the merged wave tree, stops before the pool when two branches add the
same next inventory id. Live case: run automate-2026-12-09-005520 wave 7 (2026-12-16) ran 68 min of local
CI and failed on 1 of 269 tests, because main's AL-660 (37526711) and lane L19's AL-660 (PR #1208) merged
cleanly and only the pooled `test-loop-inventory.sh` saw the duplicate. That test stays in the pool: its
fixture legs take 20-30 s, too slow for the early set. The new test also carries the two-branch fixture
(each branch green alone, clean merge, merged tree red on the duplicate id and the rows count) with
mutation controls for its early marker and for the collision. No lane-ready change: L19 parked ready at
07:25Z and main gained AL-660 at about 09:24Z, so a lane-ready merge of origin/main, or allocating ids
against origin/main, would both have passed. The merged wave tree is the first place both rows exist.
The other check-*.sh gates already run early: ci-local derives every non-test ci.yml gate into the early set.
