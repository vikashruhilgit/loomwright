# Evidence: `selvedge run` reads `selvedge.json` from the base the plan was frozen against

Recorded 2026-12-05 on branch `feature/selvedge-run-reads-config-from-frozen-base-claude` (base
commit `0465b26a`, selvedge 0.12.1 plus this change, uncommitted at the time of the run), Node.js
24.11.1, Playwright 1.65.1 with its Chromium, on macOS. It is requirement
`2026-11-28-081548-selvedge-run-reads-selvedge-json-from-the-base-the-plan-was-frozen-against`
Validation 2: in a scratch git repo with `selvedge sample-app` serving, a plan frozen with
`--base main` and a working-tree `selvedge.json` that adds an origin, a real `selvedge run` refuses
the added origin (`host_not_allowed`). `tests/test-run.sh` and `tests/test-replay.sh` pin the same
behaviour with a stub browser; this file is the real-browser run.

`$SCRATCH` below is the private temp folder the script made (`mktemp -d`); `$SELVEDGE` is this
checkout's `selvedge/`; `$PWC` is the Playwright cache `tests/lib/playwright-cache.sh` fills
(`${TMPDIR}selvedge-test-pw`). Those three paths are the only edits to the pasted output.

**How the plan is frozen.** The plan's second criterion goes to `http://localhost:4182`, the origin
only the working tree adds. `selvedge plan --freeze --base main` refuses that plan
(`origin_not_allowed`, shown below): the plan lint already reads `main`'s allowlist. So the folder
is frozen by calling `freezeRun` (`lib/plan-runs.mjs`, the freeze record's one writer) directly,
with the `config_source` `plan --base main` would record (`configSourceRecord("main")`,
`lib/env-config.mjs`). That stands in for a plan whose freeze passed and whose PR then widened
`selvedge.json`. What is shown is the runner's own per-criterion re-check, which reads the recorded
base, not the working tree.

## The script

Run as `bash v2-demo.sh "$SELVEDGE"`. Two `selvedge sample-app` processes serve `localhost:4181`
(the origin `main` allows) and `localhost:4182` (the origin the working tree adds). Each `$ …` line
in the output is one `show` call: the command, then its stdout and stderr together, then its exit
code.

```bash
#!/usr/bin/env bash
# Validation 2 demo: a plan frozen with --base main, a working-tree selvedge.json that adds an
# origin, a real `selvedge run` against `selvedge sample-app` with real Chromium.
set -u
SELVEDGE="$1"            # this checkout's selvedge/
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/selvedge-v2.XXXXXX")"
. "$SELVEDGE/tests/lib/playwright-cache.sh"
pw_require_or_skip >/dev/null || { echo "no playwright"; exit 1; }
export PLAYWRIGHT_BROWSERS_PATH
export HOME="$SCRATCH/home"; mkdir -p "$HOME"
export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export SELVEDGE_PLAYWRIGHT_MODULE="$PW_MODULE"
unset SELVEDGE_BASE SELVEDGE_RUN_DIR SELVEDGE_ENTRY
PATH="$SELVEDGE/bin:$PATH"; export PATH SELVEDGE_LIB="$SELVEDGE/lib"

bash "$SELVEDGE/bin/selvedge" sample-app --port 4181 >"$SCRATCH/app1.log" 2>&1 & A1=$!
bash "$SELVEDGE/bin/selvedge" sample-app --port 4182 >"$SCRATCH/app2.log" 2>&1 & A2=$!
trap 'kill $A1 $A2 2>/dev/null; wait $A1 $A2 2>/dev/null' EXIT
for _ in $(seq 1 50); do grep -q serving "$SCRATCH/app1.log" && grep -q serving "$SCRATCH/app2.log" && break; sleep 0.1; done

show() { printf '$ %s\n' "$*"; ( eval "$*" ) 2>&1; printf '[exit %s]\n\n' "$?"; }

mkdir -p "$SCRATCH/repo"; cd "$SCRATCH/repo" || exit 1
show 'cat "$SCRATCH/app1.log" "$SCRATCH/app2.log"'
show 'git init -q && git symbolic-ref HEAD refs/heads/main'
show "printf '%s\n' '{\"schema_version\": 1, \"origins\": [\"http://localhost:4181\"]}' > selvedge.json && git add selvedge.json && git commit -qm base && git rev-parse main"
show "printf '%s\n' '{\"schema_version\": 1, \"origins\": [\"http://localhost:4181\", \"http://localhost:4182\"]}' > selvedge.json && git diff main -- selvedge.json"
show "printf '%s\n' '- The home page at http://localhost:4181/ shows the heading \"Plain page\"' '- The home page at http://localhost:4182/ shows the heading \"Plain page\"' | selvedge criteria from-text > criteria.json && cat criteria.json"
show 'selvedge plan --init criteria.json > run-dir.txt && cat run-dir.txt'
RUN_DIR="$(cat run-dir.txt)"; export RUN_DIR
show 'node --input-type=module -e "
import { readFileSync, writeFileSync } from \"node:fs\";
import { pathToFileURL } from \"node:url\";
const C = await import(pathToFileURL(process.env.SELVEDGE_LIB + \"/criteria.mjs\").href);
const crit = JSON.parse(readFileSync(\"criteria.json\", \"utf8\"));
const step = (o) => ({ interpretation: \"The home page at \" + o + \" shows the heading Plain page.\", polarity: \"positive\", unverified_assumptions: [], steps: [{ type: \"goto\", url: o + \"/\" }, { type: \"read\", property: \"text\", locator: { role: \"heading\", name: \"Plain page\" } }, { type: \"expect\", op: \"equals\", value: \"Plain page\" }] });
const plan = { schema_version: 1, target: \"web\", criteria_sha256: C.criteriaSha256(crit.criteria), origins: [\"http://localhost:4181\", \"http://localhost:4182\"], steps_by_criterion: { [crit.criteria[0].id]: step(\"http://localhost:4181\"), [crit.criteria[1].id]: step(\"http://localhost:4182\") } };
writeFileSync(process.env.RUN_DIR + \"/plan.json\", JSON.stringify(plan, null, 2) + \"\\n\");
" && cat "$RUN_DIR/plan.json"'
show 'selvedge plan --freeze "$RUN_DIR" --base main'
show 'node --input-type=module -e "
import { readFileSync } from \"node:fs\";
import { pathToFileURL } from \"node:url\";
const L = (m) => import(pathToFileURL(process.env.SELVEDGE_LIB + \"/\" + m).href);
const [P, E, C] = await Promise.all([L(\"plan-runs.mjs\"), L(\"env-config.mjs\"), L(\"criteria.mjs\")]);
const crit = JSON.parse(readFileSync(\"criteria.json\", \"utf8\"));
const plan = JSON.parse(readFileSync(process.env.RUN_DIR + \"/plan.json\", \"utf8\"));
P.freezeRun({ root: E.repoRoot(), runDir: process.env.RUN_DIR, plan, criteriaSha256: C.criteriaSha256(crit.criteria), ...(E.configSourceRecord ? { configSource: E.configSourceRecord(\"main\") } : {}) });
" && cat "$RUN_DIR/freeze.json" && tail -n 1 .selvedge/runs.jsonl'
show 'selvedge env check'
show 'selvedge run "$RUN_DIR"'
show 'node -e "const v = JSON.parse(require(\"fs\").readFileSync(process.env.RUN_DIR + \"/verdict.json\", \"utf8\")); for (const [id, c] of Object.entries(v.criteria)) console.log(id, c.verdict, c.reason)"'
```

## Output

Verdict: PASS for 2026-11-28-081548-selvedge-run-reads-selvedge-json-from-the-base-the-plan-was-frozen-against Validation 2

```
$ cat "$SCRATCH/app1.log" "$SCRATCH/app2.log"
selvedge sample app: serving on http://localhost:4181 (Ctrl-C to stop)
pages: http://localhost:4181/cart, http://localhost:4181/echo, http://localhost:4181/slow
in your demo repo: selvedge env init --port 4181
selvedge sample app: serving on http://localhost:4182 (Ctrl-C to stop)
pages: http://localhost:4182/cart, http://localhost:4182/echo, http://localhost:4182/slow
in your demo repo: selvedge env init --port 4182
[exit 0]

$ git init -q && git symbolic-ref HEAD refs/heads/main
[exit 0]

$ printf '%s\n' '{"schema_version": 1, "origins": ["http://localhost:4181"]}' > selvedge.json && git add selvedge.json && git commit -qm base && git rev-parse main
e295bdca2ab4e3e4d06b8cac31bbee24a90f021c
[exit 0]

$ printf '%s\n' '{"schema_version": 1, "origins": ["http://localhost:4181", "http://localhost:4182"]}' > selvedge.json && git diff main -- selvedge.json
diff --git a/selvedge.json b/selvedge.json
index 091c5c1..d004ef1 100644
--- a/selvedge.json
+++ b/selvedge.json
@@ -1 +1 @@
-{"schema_version": 1, "origins": ["http://localhost:4181"]}
+{"schema_version": 1, "origins": ["http://localhost:4181", "http://localhost:4182"]}
[exit 0]

$ printf '%s\n' '- The home page at http://localhost:4181/ shows the heading "Plain page"' '- The home page at http://localhost:4182/ shows the heading "Plain page"' | selvedge criteria from-text > criteria.json && cat criteria.json
selvedge criteria: 2 criteria from stdin
{
  "schema_version": 1,
  "source": null,
  "criteria": [
    {
      "id": "c-2f5d84eb9234",
      "text": "The home page at http://localhost:4181/ shows the heading \"Plain page\""
    },
    {
      "id": "c-0bef34746785",
      "text": "The home page at http://localhost:4182/ shows the heading \"Plain page\""
    }
  ]
}
[exit 0]

$ selvedge plan --init criteria.json > run-dir.txt && cat run-dir.txt
selvedge plan: run folder created with criteria.json; write plan.json there, then: selvedge plan --freeze $SCRATCH/repo/.selvedge/runs/20261205T155116Z-30a192
$SCRATCH/repo/.selvedge/runs/20261205T155116Z-30a192
[exit 0]

$ node --input-type=module -e "
import { readFileSync, writeFileSync } from \"node:fs\";
import { pathToFileURL } from \"node:url\";
const C = await import(pathToFileURL(process.env.SELVEDGE_LIB + \"/criteria.mjs\").href);
const crit = JSON.parse(readFileSync(\"criteria.json\", \"utf8\"));
const step = (o) => ({ interpretation: \"The home page at \" + o + \" shows the heading Plain page.\", polarity: \"positive\", unverified_assumptions: [], steps: [{ type: \"goto\", url: o + \"/\" }, { type: \"read\", property: \"text\", locator: { role: \"heading\", name: \"Plain page\" } }, { type: \"expect\", op: \"equals\", value: \"Plain page\" }] });
const plan = { schema_version: 1, target: \"web\", criteria_sha256: C.criteriaSha256(crit.criteria), origins: [\"http://localhost:4181\", \"http://localhost:4182\"], steps_by_criterion: { [crit.criteria[0].id]: step(\"http://localhost:4181\"), [crit.criteria[1].id]: step(\"http://localhost:4182\") } };
writeFileSync(process.env.RUN_DIR + \"/plan.json\", JSON.stringify(plan, null, 2) + \"\\n\");
" && cat "$RUN_DIR/plan.json"
{
  "schema_version": 1,
  "target": "web",
  "criteria_sha256": "9f49692420ccb716fe13aed9cc068a06b292c743f9011dc47fd7646a99975f62",
  "origins": [
    "http://localhost:4181",
    "http://localhost:4182"
  ],
  "steps_by_criterion": {
    "c-2f5d84eb9234": {
      "interpretation": "The home page at http://localhost:4181 shows the heading Plain page.",
      "polarity": "positive",
      "unverified_assumptions": [],
      "steps": [
        {
          "type": "goto",
          "url": "http://localhost:4181/"
        },
        {
          "type": "read",
          "property": "text",
          "locator": {
            "role": "heading",
            "name": "Plain page"
          }
        },
        {
          "type": "expect",
          "op": "equals",
          "value": "Plain page"
        }
      ]
    },
    "c-0bef34746785": {
      "interpretation": "The home page at http://localhost:4182 shows the heading Plain page.",
      "polarity": "positive",
      "unverified_assumptions": [],
      "steps": [
        {
          "type": "goto",
          "url": "http://localhost:4182/"
        },
        {
          "type": "read",
          "property": "text",
          "locator": {
            "role": "heading",
            "name": "Plain page"
          }
        },
        {
          "type": "expect",
          "op": "equals",
          "value": "Plain page"
        }
      ]
    }
  }
}
[exit 0]

$ selvedge plan --freeze "$RUN_DIR" --base main
plan_invalid: (plan): origin_not_allowed: origin http://localhost:4182 is not allowed by selvedge.json
plan_invalid: c-0bef34746785: origin_not_allowed: steps[0].url "http://localhost:4182/": origin http://localhost:4182 is not allowed by selvedge.json
selvedge plan: plan_invalid: 2 problem(s) in $SCRATCH/repo/.selvedge/runs/20261205T155116Z-30a192/plan.json; nothing was hashed
[exit 2]

$ node --input-type=module -e "
import { readFileSync } from \"node:fs\";
import { pathToFileURL } from \"node:url\";
const L = (m) => import(pathToFileURL(process.env.SELVEDGE_LIB + \"/\" + m).href);
const [P, E, C] = await Promise.all([L(\"plan-runs.mjs\"), L(\"env-config.mjs\"), L(\"criteria.mjs\")]);
const crit = JSON.parse(readFileSync(\"criteria.json\", \"utf8\"));
const plan = JSON.parse(readFileSync(process.env.RUN_DIR + \"/plan.json\", \"utf8\"));
P.freezeRun({ root: E.repoRoot(), runDir: process.env.RUN_DIR, plan, criteriaSha256: C.criteriaSha256(crit.criteria), ...(E.configSourceRecord ? { configSource: E.configSourceRecord(\"main\") } : {}) });
" && cat "$RUN_DIR/freeze.json" && tail -n 1 .selvedge/runs.jsonl
{
  "schema_version": 1,
  "ts": "2026-12-05T15:51:16.516Z",
  "run_id": "20261205T155116Z-30a192",
  "criteria_sha256": "9f49692420ccb716fe13aed9cc068a06b292c743f9011dc47fd7646a99975f62",
  "plan_sha256": "f05ace5f4505306120c30dc365bf092caa4019ed5cc4aaca8b45850280eeade0",
  "plan_revision": 1,
  "plan_time_actions": 0,
  "planner_tokens": null,
  "planner_token_budget": null,
  "config_source": {
    "kind": "base",
    "ref": "main",
    "commit": "e295bdca2ab4e3e4d06b8cac31bbee24a90f021c"
  }
}
{"event":"freeze","ts":"2026-12-05T15:51:16.516Z","run_id":"20261205T155116Z-30a192","criteria_sha256":"9f49692420ccb716fe13aed9cc068a06b292c743f9011dc47fd7646a99975f62","plan_sha256":"f05ace5f4505306120c30dc365bf092caa4019ed5cc4aaca8b45850280eeade0","plan_revision":1,"plan_time_actions":0,"planner_tokens":null,"config_source":{"kind":"base","ref":"main","commit":"e295bdca2ab4e3e4d06b8cac31bbee24a90f021c"}}
[exit 0]

$ selvedge env check
config source: working tree (no --base)
origins:
  http://localhost:4181 (local)
  http://localhost:4182 (local)
allow_remote: false
allow_remote_mutation: false
hooks: none
hook approval: no hooks
scope: the guard covers the browser only; the verifier's shell is not behind the proxy (hooks and shell commands are not contained)
env check: ok
[exit 0]

$ selvedge run "$RUN_DIR"
selvedge run: c-0bef34746785: host_not_allowed: goto "http://localhost:4182/" is not an origin selvedge.json allows
selvedge run: playwright 1.65.1 from SELVEDGE_PLAYWRIGHT_MODULE ($PWC/node_modules/playwright/index.mjs)
selvedge run: c-2f5d84eb9234: running 3 step(s)
PASS c-2f5d84eb9234
BLOCKED host_not_allowed c-0bef34746785
verdict BLOCKED $SCRATCH/repo/.selvedge/runs/20261205T155116Z-30a192/verdict.json
[exit 2]

$ node -e "const v = JSON.parse(require(\"fs\").readFileSync(process.env.RUN_DIR + \"/verdict.json\", \"utf8\")); for (const [id, c] of Object.entries(v.criteria)) console.log(id, c.verdict, c.reason)"
c-2f5d84eb9234 PASS null
c-0bef34746785 BLOCKED host_not_allowed
[exit 0]
```

`freeze.json` and the folder's freeze line both record `config_source`
`{"kind": "base", "ref": "main", "commit": "<main's sha>"}`. `selvedge env check` (no `--base`)
shows the working tree allows both origins, and `selvedge run` still refuses the goto to
`http://localhost:4182/` with `BLOCKED host_not_allowed` before any browser opens for it, because
it reads `<commit>:selvedge.json`. The criterion on `http://localhost:4181` ran in real Chromium and
PASSed.

## Before this change, for contrast

The same script with `$SELVEDGE` set to the base commit's `selvedge/` (`git archive 0465b26a
selvedge`, extracted to a temp folder). There `freezeRun` takes no `configSource`, so the folder
records no config source:

```
{
  "schema_version": 1,
  "ts": "2026-12-05T15:51:19.107Z",
  "run_id": "20261205T155118Z-926792",
  "criteria_sha256": "9f49692420ccb716fe13aed9cc068a06b292c743f9011dc47fd7646a99975f62",
  "plan_sha256": "f05ace5f4505306120c30dc365bf092caa4019ed5cc4aaca8b45850280eeade0",
  "plan_revision": 1,
  "plan_time_actions": 0,
  "planner_tokens": null,
  "planner_token_budget": null
}
{"event":"freeze","ts":"2026-12-05T15:51:19.107Z","run_id":"20261205T155118Z-926792","criteria_sha256":"9f49692420ccb716fe13aed9cc068a06b292c743f9011dc47fd7646a99975f62","plan_sha256":"f05ace5f4505306120c30dc365bf092caa4019ed5cc4aaca8b45850280eeade0","plan_revision":1,"plan_time_actions":0,"planner_tokens":null}
```

and the run read the working tree, so the goto to the added origin ran and PASSed:

```
$ selvedge run "$RUN_DIR"
selvedge run: playwright 1.65.1 from SELVEDGE_PLAYWRIGHT_MODULE ($PWC/node_modules/playwright/index.mjs)
selvedge run: c-2f5d84eb9234: running 3 step(s)
selvedge run: c-0bef34746785: running 3 step(s)
PASS c-2f5d84eb9234
PASS c-0bef34746785
verdict PASS $SCRATCH/repo/.selvedge/runs/20261205T155118Z-926792/verdict.json
[exit 0]

$ node -e "const v = JSON.parse(require(\"fs\").readFileSync(process.env.RUN_DIR + \"/verdict.json\", \"utf8\")); for (const [id, c] of Object.entries(v.criteria)) console.log(id, c.verdict, c.reason)"
c-2f5d84eb9234 PASS null
c-0bef34746785 PASS null
[exit 0]
```

## Proposed selvedge/CHANGELOG.md entry

Selvedge releases on its own and this change does not bump it (no edit to
`selvedge/.claude-plugin/plugin.json`, its `.claude-plugin/marketplace.json` entry or
`selvedge/CHANGELOG.md`, and no `changelog.d/` fragment). The owner approves the release
separately; this is the proposed entry, under the next release heading:

```markdown
- **`run` reads `selvedge.json` from the base the plan was frozen against.** A freeze records
  `config_source` in `freeze.json` and in its `runs.jsonl` freeze line: with `plan --base <ref>`,
  the ref and the commit it named (`{"kind": "base", "ref", "commit"}`), else
  `{"kind": "working_tree"}`. `run` and `run --replay` read the allowlist, hooks and `auth` from
  that commit (`git show <commit>:selvedge.json`, never the ref again, never the working tree), and
  run the `reset` / `seed` hooks as `selvedge env hook <name> --base <commit>`, so a PR can no
  longer widen its own origin allowlist or change its hooks between plan and run. A `freeze.json`
  and freeze line that disagree on `config_source` are `plan_modified`; a recorded base that cannot
  be read (the commit pruned, the file absent, not JSON or not valid) is `base_config_unreadable`
  with nothing claimed or written. `run --base <ref>` (new) only asserts the recorded commit: any
  other is the new reason `base_mismatch`. A plan frozen without `--base` reads the working tree as
  before; a folder frozen by an older Selvedge does too, with one stderr line saying it records no
  config source.
```
