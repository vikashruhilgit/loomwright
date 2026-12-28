<!-- bump: patch -->
The PR reviewer waits for its helpers, so a review is no longer cut off before it is posted
The `claude-review` workflow now sets `CLAUDE_CODE_DISABLE_BACKGROUND_TASKS: '1'`. Claude Code runs a helper agent in the background by default and the pinned action closes the session at the first result, so a reviewer that ended its turn to wait for a helper lost its review (PR #1315). A helper now finishes before the reviewer goes on. The reviewer's tools and permissions are unchanged, and nothing in the plugin itself changes.
