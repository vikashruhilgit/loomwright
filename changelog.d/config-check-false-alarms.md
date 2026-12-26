<!-- bump: patch -->
The run-start config check no longer refuses over five things that change by themselves
With an approved config, an unattended run refused to start after events that are no change of the owner's setup. Four are
now let through, each only in its exact form: the marker file `.in_use/<digits>` in a plugin's folder, which the CLI writes while
a session is open; a refreshed marketplace listing (a marketplace is judged by its source, and an installed plugin by its
own files); an update of the CLI itself (the version is recorded, and one below the floor still refuses); and the
settings file `/automate` writes into a fresh lane, when it is exactly that file for the same plugin folder. One more hook,
setting or word in the lane's file, any other file in `.in_use/`, a marketplace that points somewhere else or a changed
plugin file still refuses. A lane made before a plugin update still refuses after it, because its file names the old folder.
The fifth was Loomwright's own doing: its hook scripts let
Python leave a `__pycache__` folder in the plugin's folder, so the first finished worker after an approval read as a change
(on Macs with Apple's Python the cache lives elsewhere, which hid it). The scripts no longer write one, and the check still
looks at such folders, because Python runs what is in them. Another plugin whose Python hooks write a cache still reads as
changed. With no approved file, nothing changes.
