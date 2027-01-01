# Sending to Grok from here

Only if the person already has Grok's command-line tool and is signed in. Otherwise give them the prompt and pictures as usual.

1. Run `frame send --check`. It sends nothing. If it stops, tell the person what it found, and don't look for a way round it.
2. Show the person the whole prompt, every picture that will be uploaded, and how many sends you want. Each send uses their plan. Ask.
3. Once they say yes, save the prompt in a file and run one line for each send they agreed to:

```text
frame send PROMPT.txt OUT.png --shape 16:9 --words "their exact yes"
frame send PROMPT.txt OUT.png --with ROOM.png FACE.png --words "their exact yes"
frame send PROMPT.txt OUT.mp4 --start APPROVED.png --seconds 6 --words "their exact yes"
```

A yes covers only what they were shown. If a send fails after leaving, it may still have used their plan, so ask before trying again. Then carry on as with any other file: `frame add`, or in a film its reality sheet and `frame film check`.

## What goes to xAI
The prompt, the attached pictures under plain names, Grok's own standard text, and a folder name that means nothing. A photo's hidden place and date are removed.

Left alone, Grok also sends the person's own instructions and the names and folders of their skills. So Frame runs it with an empty home folder, asks Grok's own `inspect` what it can see, and sends nothing unless that is empty. Afterwards it reads Grok's record of the send. If that shows the person's home folder or account name, it says so, and you stop sending.

Frame never opens the login. It only tells Grok where it is. No API key is passed on, so nothing can be charged to one. Never buy credits or change billing for them.

## For other programs
Add `--json`. It prints one object, and the exit code is 0 only if `ok` is true.

| Field | Meaning |
|---|---|
| `ok` | It worked |
| `sent` | Something left this computer. `false` means it's safe to try again |
| `stage`, `why` | If it stopped: `setup`, `private` or `made`, and the reason in plain words |
| `file`, `width`, `height`, `seconds`, `extra` | What was made. `extra` lists any it made beyond the one asked for |
| `word_for_word` | Whether Grok passed the prompt on unchanged. `null` means its record didn't say |
| `tries`, `took`, `tool` | How many times it called the tool, how many seconds it took, and which one |
| `private` | Anything private it found, before or after. Empty is good |
