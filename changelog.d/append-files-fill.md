<!-- bump: minor -->
Per-PR parallel runs start items that share only files the owner lists as append-only

A per-PR `/automate --parallel N` run (`wave: off`) kept items waiting whenever they declared a file a running lane also declared. On a repo where nearly every item adds a row to the same contract index or regenerates the same manifest, that meant most of the Queue waited on one file: a live run ran 2 of its 5 lanes, with four items waiting on `same_files`, most of them on `loomwright/docs/ARCHITECTURE_CONTRACTS.md` or `loomwright/capabilities.json`.

The per-repo automation profile has a new owner-only key, `append_files`: a list of exact file paths that many items append to, set through `/setup automate` or Studio's Run settings and refused inside a run, lane or hook. In a per-PR run, `plan-waves` (and so `lane-fill`) and the lane scope re-gate leave those files out of the overlap they compute. Two items that share only listed files now run side by side. Every other shared file still waits or asks `AUT-OVERLAP`. Wave runs, item lists and an unset or unreadable profile behave as before, and `--touches` (the scope fence) still reads the full set.

The exemption moves where a clash in a listed file is caught, and nothing resolves it for the owner. When the second PR merges, its lane's catch-up and the `lane-base-check` re-pass merge the new base into it, and a conflict there parks the lane `escalated`. The `--auto-merge` gate still requires the head to contain the current base.
