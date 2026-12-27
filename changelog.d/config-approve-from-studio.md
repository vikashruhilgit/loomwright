<!-- bump: minor -->
Loomwright Studio can approve setup changes, bound to exactly what the owner saw
`config-integrity.sh approve --confirm --owner-host studio --expect <review_id>` needs no terminal. It refuses inside
or under a Claude session, for any caller but the running Studio service itself, when the caller cannot be read, and
when the setup no longer has the fingerprint `review --json` gave. A file that moves in between approves nothing. The
approved file now records who approved and by which path, and both forms of approve hold one lock, so two at once keep
both parts. The terminal form is as strict as before. `capabilities.json` publishes the action `config-approve` with
the new `owner_tap_only` flag: only the owner's own press may start it. Limit: a hostile program running as the owner
could imitate the call or write the approved file itself.
