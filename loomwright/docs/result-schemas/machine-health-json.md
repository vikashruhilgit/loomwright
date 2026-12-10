## MACHINE_HEALTH_JSON

The document `scripts/machine-health.sh --json` prints: ONE read-only sample of this machine — load, CPUs, memory and swap, free disk per volume, and the heaviest processes, each with an owner (Studio decision D70). It is the one source the hold rule (`automate-hold.sh`), the janitor's leaked-process group (`janitor-report.sh`) and a host's health page read, so they never disagree about a number. The script's header is the code-level authority for every reader and owner rule; this file is the contract for the keys.

> **Not a hook-validated result block.** A script's stdout. No hook validates it.

**Fail-SAFE.** Exit 0 on every reading, even an unreadable one: a value that could not be read is `null`. Exit 2 only on a usage error (one line on stderr). It never signals a process and writes nothing but its own temp dir. It runs under `LC_ALL=C`, so the numbers are the same under any locale (`de_DE` included).

**Versioning.** `schema_version: 1`. A new key is additive and keeps the version (`schema-versioning.md`). A client must ignore keys it does not know.

### Calls

```
machine-health.sh --json [--top N] [--no-procs] [--root <checkout>]... [--disk <path>]...
machine-health.sh --owner-of <pid> [--root <checkout>]...
```

`--top N` (default 10) rows per `top` list; `--no-procs` skips the process scan (`processes.state: "not_sampled"`, every process list `[]`) — the hold rule samples this way. `--root` names a known checkout (repeatable; else `LOOMWRIGHT_KNOWN_CHECKOUTS`, else the current checkout). `--disk` adds a path whose volume is reported. `--owner-of` prints one line `<owner>\t<lstart>\t<cmd_hash>` for one live pid — the re-check the janitor's guarded stop runs.

### The document

| Key | Type | Meaning and null rule |
|---|---|---|
| `schema_version` | integer | Always `1` |
| `generated_at` | string | UTC ISO 8601 time of the sample |
| `os` | string | `"darwin"` \| `"linux"` \| `"other"` (any other `uname -s`; no reader runs there, so load and memory read `null`) |
| `load` | object | `{load1, load5, load15}`: numbers, each `null` when unreadable |
| `cpus` | integer \| null | Logical CPUs |
| `admission` | object \| null | `machine-load.sh --json` verbatim: Loomwright's own admission state (`state` `ok`\|`busy`\|`overloaded`\|`unknown`, `busy_at`, `overloaded_at`, `load_per_cpu`, `mem_pressure`); `null` when it printed nothing |
| `memory` | object | `{pressure, pressure_source, total_mb, free_mb, available_mb, compressed_mb, swap_used_mb, swap_total_mb}`. `pressure` is the OS's own level (`ok`\|`busy`\|`overloaded`\|`unknown`, as admission reads it); judge memory by it — macOS "free" is misleading under compression. Each number `null` when unreadable; `compressed_mb` is `null` on Linux |
| `disks` | array | One `{mount, paths, total_mb, free_mb, used_pct, warn}` per volume of `$HOME`, `/`, `$TMPDIR` and every `--disk`. `paths` lists the requested paths on that volume; `warn` is `true` when `free_mb` is below `thresholds.disk_warn_mb.value` |
| `thresholds` | object | `{admission: {busy_at, overloaded_at, source}, disk_warn_mb: {value, source}, rule}`. `source` is `"loomwright_default"` or `"env"` (`LOOMWRIGHT_LOAD_BUSY` / `_OVERLOADED`, `LOOMWRIGHT_DISK_WARN_MB`, default 10240). `rule` is this machine's hold rule (`automate-hold-json.md`) or `null`. Facts only: machine-health judges nothing for the hold |
| `warnings` | array of strings | `disk_low <mount> free=<n>MB below <n>MB`, one per warned volume. A warning never holds anything; a disk holds a run only through the owner's rule |
| `processes` | object | `{state, note, seen}`: `state` `"ok"` \| `"not_sampled"` (`--no-procs`) \| `"skipped"` (a hermetic test with no snapshot) \| `"unavailable"` (`ps` failed or printed nothing); `note` why, or `null`; `seen` the number of processes read (`0` when none were) |
| `top` | object | `{by_cpu, by_rss}`: the N heaviest process rows each way |
| `orphans` | array | Every process row whose owner is `checkout_orphan:…` |
| `checkouts` | array of strings | The known checkouts the owners were judged against |

**A process row:** `{pid, ppid, lstart, etime, etime_s, cpu_pct, rss_mb, tty, command, cwd, cmd_hash, owner}`. `command` is cut at 200 characters; `cwd` is `null` when it cannot be read (another user's process, a process gone between reads); `cmd_hash` is `sha1:<hex>` of the full command; `lstart` the process start time as `ps` prints it. With `pid` and `lstart` it names one process exactly (a recycled pid has another start).

**`owner`** (first match wins, walking the process and its parent chain):

| Owner | Meaning |
|---|---|
| `registered:<kind>` | The pid, or an ancestor, is a live `proc-registry.sh` entry |
| `ci_slot` | The pid, or an ancestor, holds a machine-wide CI slot |
| `lane:<run>/<L>` | Its cwd is a lane path of a lane table, or below it |
| `host_session:<pid>` | It, or an ancestor, is a live host session (`claude`), or a host session runs below it (a wrapper) |
| `checkout_orphan:<path>` | Its cwd is inside a known checkout (the checkout, a linked worktree, its `-lanes/` folder), no live host session is on its chain, and it has no controlling terminal — a process the owner runs in a terminal is theirs |
| `other` | Anything else |
