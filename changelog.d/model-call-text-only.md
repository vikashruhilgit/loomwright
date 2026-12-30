<!-- bump: patch -->
Text given to the Claude reviewer and to the requirement check is only text
Both calls now fix the Claude CLI's own setting for this. Neither needs a skill, so nothing else about them changes. A provider file can fix a setting for its CLI with `PROVIDER_SET_ENV`; the shared launcher always passes it on.
