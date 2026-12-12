<!-- bump: patch -->
lane-answer --deliver-pending usage names the answer flags it refuses
The `automate-lanes.sh` header's `lane-answer <lane_dir> --deliver-pending` usage now says it takes no answer of its own: `--answer`, `--answers-file` or `--note-file` is refused, and stdin is never read. The refusal itself shipped with the no-stdin answer flags; only the usage text was missing it.
