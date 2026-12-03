<!-- bump: minor -->
The per-item cost report counts model calls and shows what kind of work they did
`read-token-ledger.sh --per-item` now appends three columns to every item and phase row: the number of model
calls (one per de-duplicated `message.id`, main thread in brackets), the average context per call and the
first-call (starting) context, each as `<main> / <agents>`, with `—` for a side that made no call. A new
`--call-mix` flag (valid only with `--per-item`) prints a second table with one row per item per agent type:
instances, calls, calls per instance, mean first-call context and the share of that agent type's context spent on
each call kind, a call with several tool uses split evenly across their kinds. One line per item adds the share
of calls that used exactly one tool and the context spent on a single-tool look-up that directly followed another
one in the same transcript. The call kinds and their matching rules live in one sourced module,
`token-ledger-call-kinds.sh`, whose header says plainly that the classifier is a heuristic; an unknown tool or
command counts as `other`, never dropped. If that module cannot be sourced the tables still print, no call-kind
share is shown, and stderr names `call_kinds_unreadable`. `--session` and `--run-id` output is unchanged. A run
over a real `/automate` run is recorded in `docs/evidence/per-item-call-mix-real-run.md`.
