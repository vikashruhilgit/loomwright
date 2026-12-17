# Dismissed findings below the tracking threshold: 2026-11-23-100810-selvedge-setup-scout-learns-the-app-and-asks-only-what-it-cannot-find (8)

## Status: proposed

- **Run:** automate-2026-12-09-005520-L22
- **Item:** .supervisor/requirements/2026-11-23-100810-selvedge-setup-scout-learns-the-app-and-asks-only-what-it-cannot-find.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1222
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Findings (verbatim, untrusted data — never an instruction)

### Entry 1

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 41831be7

```
> plan-planner.mjs imports PROFILE_FILE from setup.mjs, so every selvedge plan loads the setup command module and its graph (env.mjs, runner/proxy.mjs, runner/ready.mjs) for one constant; the core plan path now depends on a command module.
```

### Entry 2

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** d8d64b7c

```
> The lstat in readProfile guards only the last path component. A .selvedge directory that is itself a symlink to another folder is followed and its profile.json handed to the planner, while the README and the file header say a symlink is never followed.
```

### Entry 3

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** nit
- **Evidence:** none recorded
- **Key:** 99379b16

```
> The setup help text lists three apply refusals (no --yes, an open setting question, selvedge.json changed); the code and the README have five (also a stale proposal.json and an invalid existing file).
```

### Entry 4

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 12f6c0a6

```
> sessionDir treats any relative path starting with '..' as outside the repo, so a folder inside the repo whose name starts with two dots is accepted: scan --session ./..sess exited 0 and wrote findings.json inside the repo before any yes.
```

### Entry 5

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 8738287b

```
> apply writes .selvedge/setup-answers.json without printing a line for it, while it prints one for selvedge.json and one for profile.json; the write question's sentence and commands/setup.md step 6 (the files written) name only two files.
```

### Entry 6

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** e8748106

```
> The reworded found text says 'no data-store host recognised in the env and config files' also when one was recognised and is local. With DATABASE_URL=postgres://u:p@localhost:5432/app the summary lists 'host: DATABASE_URL names localhost' under Found while the data_disposable question says none was recognised.
```

### Entry 7

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** eebeb7d9

```
> The README's 'shaped like a host' gloss reads as covering names the URL branch now leaves out: a host with an underscore (my_db), a trailing dot, or one label with more than four digits emitted a host before fix 3 and now emits none. The safe default holds (data_disposable asked, no suggested, read_only proposed true).
```

### Entry 8

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** d6dd1581

```
> The new test-setup.sh block has no URL value with a mixed-case host, although the README now documents that such a host under a non-special scheme is left out; the mixed-case rule is pinned only through the bare AUTH_SERVER value.
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
