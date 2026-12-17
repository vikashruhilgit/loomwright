<!-- bump: minor -->
A scope re-gate answer line names who chose it, so a host's agent is never recorded as the owner
`lane-answer <lane> scope_hold` takes `--answered-by <who>`: when a host's agent answers for the owner (Studio's
Manager in auto mode), the parent run file now reads `scope re-gate: L22 answered LP-SCOPE: Extend Touches (by
manager, auto mode, via studio-manager)` instead of `owner answered`. Before, every answer read `owner answered`
whoever chose, and `via` named only the client, so live run automate-2026-12-09-005520 recorded the Manager's own
LP-SCOPE answers for L20, L21 and L22 as the owner's, and the Manager then cited them back as the owner's precedent.
The owner's own answers (no flag, or `--answered-by owner`) keep `owner answered`. An answerer outside 1–48 of
letters, digits, space and `_.,-` starting with a letter or digit is refused with nothing written, so a bad value is never recorded as the owner's.
