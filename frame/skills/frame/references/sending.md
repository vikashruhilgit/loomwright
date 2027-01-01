# Sending to an AI from here

Frame works with any picture or video AI. `frame makers` says which can be asked from this computer. For any other, work by hand: `frame make NAME --maker hand` gives the words and the pictures to attach, and you ask for the files back.

1. Run `frame makers`. It sends nothing. If one isn't ready, tell the person why, and don't look for a way round it.
2. Show the person the whole prompt, every picture that will be uploaded, which AI, and how many. Each one uses their plan. Ask.
3. Once they say yes:

```text
frame make NAME --maker grok --count 3 --words "their exact yes"
frame send PROMPT.txt OUT.png --maker grok --with ROOM.png FACE.png --words "their exact yes"
frame send PROMPT.txt OUT.mp4 --maker grok --start APPROVED.png --seconds 6 --words "their exact yes"
```

Add `--end PICTURE` for a clip that has to end on a picture, and `--quality` if the AI offers a choice. For a film's clip, add `--film NAME`, and it takes the quality that film keeps: `frame film quality NAME 720p`. A `--quality` of its own wins.

`frame make` is for a request. It uses the request's own prompt and step, and adds each result as a version that remembers who made it. `frame send` is for one loose file, such as a film's. After it, carry on with the reality sheet and `frame film check`.

A yes covers only what they were shown, and for `frame send`, one send. If something fails after it was sent, it may still have used their plan, so ask before trying again.

## What goes out
The prompt, the attached pictures under plain names, the maker's own standard text, and a folder name that means nothing. A photo's hidden place and date are removed.

Left alone, Grok also sends the person's own instructions and the names and folders of their skills. So every maker runs with an empty home folder, and has to show that it sees nothing private, or nothing is sent. Afterwards Frame reads its record of the send. If that shows the person's home folder or account name, it says so, and you stop sending.

Frame never opens a login. It only tells the maker where it is. No API key is passed on, so nothing can be charged to one. Never buy credits or change billing for them.

## For other programs
Add `--json`. It prints one object, and the exit code is 0 only if `ok` is true. `format` goes up when a change could break a reader.

| Field | Meaning |
|---|---|
| `ok` | It worked |
| `sent` | Something left this computer. `false` means it's safe to try again |
| `stage`, `why` | If it stopped: `setup`, `private`, `made` or `added`, and the reason in plain words |
| `private` | Anything private it found, before or after. Empty is good |
| `versions`, `asked`, `notes`, `sends` | From `frame make`: what was added, how many were asked for, what to tell the person, and each send |
| `file`, `width`, `height`, `seconds`, `extra` | From `frame send`: what was made. `extra` is any beyond the one asked for |
| `word_for_word` | Whether the prompt was passed on unchanged. `null` means the record didn't say |
| `tries`, `took`, `did` | How often it called its tool, how many seconds it took, and what kind of job it was |
| `by_hand` | From `--maker hand`: the words, the pictures to attach, and what to run afterwards |

`frame makers --json` lists `id`, `label`, `ready`, `why`, `by_hand`, and under `can` what each does: `picture`, `change` and `clip`, with shapes, lengths, whether a last picture works, and `quality`. An empty `quality` means there is nothing to choose, and `null` means you choose it in that AI yourself. `tried` is what has worked through Frame on the real service.

## Adding a maker
One file in `lib/makers`, with the same parts as `grok.py`: `LABEL`, `CAN`, `TRIED`, `ready`, `settings`, `private` and `make`. `private` has to prove that the tool sees nothing of the person's. If a tool can't show that, it stays by hand. Try it on a stand-in first, as `tests/test_send.py` does.
