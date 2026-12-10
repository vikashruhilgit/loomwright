<!-- bump: minor -->
A held --parallel lane's scope decision is the owner's question, and a held answer wakes lane-wait
A lane held at the scope re-gate whose check needs the owner (LP-SCOPE for a widening alone, AUT-OVERLAP for an
overlap or an unreadable set) is now a real owner question in `lane-status --inbox` and `--inbox --json`:
`tool_use_id: "scope_hold"`, the right header, a question naming the lane, files and widening paths, and labels that
map one-to-one onto `lane-scope-decide` (Serialize only when exactly one other lane shares files). The owner answers
it from a host or a session with `lane-answer <lane_dir> scope_hold --owner-command '<cmd>'`, which re-checks, accepts
only those labels, records the answer on the coordinator run file and runs the matching `lane-scope-decide` with its
`--gate`. Before, a coordinator that could not ask left the lane held with nothing a host could show or answer (run
automate-2026-12-09-005520, L6 sat 15 minutes). `lane-wait` now also reports `deliver <lane> <id>` once admission
would let a HELD answer through, so a coordinator waiting in it delivers the answer with `--deliver-pending` instead of
leaving it `answer_pending` until the next manual resume. The host contract is in
`docs/result-schemas/lane-status-json.md` §"`--inbox --json`".
