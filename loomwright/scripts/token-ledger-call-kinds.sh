#!/usr/bin/env bash
# token-ledger-call-kinds.sh — the ONE call-kind classifier for read-token-ledger.sh --per-item
# --call-mix. MEANT TO BE SOURCED; it only sets CALL_KIND_JQ (the progress-line-match.sh idiom).
#
# CALL_KIND_JQ is a jq `def`, prepended to a reader's program. `call_kind` takes ONE transcript
# `tool_use` content block (`{name, input}`) and returns ONE kind label; `call_kinds` is the list below
# in column order. A reader that cannot source this file names `call_kinds_unreadable` and shows no
# call-kind share (never a guessed one).
#
# THE KINDS — a fixed, closed list (this header is its one home; docs point here):
#   look-up        Grep, Glob, LS, ToolSearch, WebSearch, WebFetch, LSP; a Bash command whose first
#                  word is grep/egrep/fgrep/rg/ag/ack, find/fd, ls/tree, wc/stat/file/du, which/type,
#                  jq/awk, diff/cmp/comm, realpath/readlink/basename/dirname/pwd, ps/pgrep/lsof/mdfind
#   read           Read, NotebookRead; a Bash command whose first word is cat/head/tail/less/more/nl/bat,
#                  or sed without -i
#   tests/checks   a Bash command that runs a test or check: bash/sh/zsh with -n, or a script whose
#                  name starts test/check/validate/verify/lint/ci-local/run-tests/selftest or carries a
#                  -test/_tests word, or that sits in a tests/ (test/) directory; such a script run
#                  directly; pytest/jest/vitest/mocha/bats/
#                  shellcheck/eslint/tsc/ruff/mypy/flake8/pylint/rubocop/prettier; npm/pnpm/yarn/bun/npx
#                  test/lint/check/typecheck; go/cargo test/vet/clippy/check; make test/check/lint;
#                  node/python/deno --test, -m pytest/unittest or a *test* script
#   edit/write     Edit, MultiEdit, Write, NotebookEdit; a Bash command whose first word is
#                  cp/mv/rm/mkdir/touch/chmod/ln/tee/patch/install, or sed/perl -i; or a Bash command
#                  whose deciding segment writes a file whatever its first word: an unquoted `>`, `>>`,
#                  `>|` or `&>` redirect to a file (`cat > f <<EOF`, `echo x >> f`, `jq . a > b`), or
#                  a `| tee <file>` pipeline stage. A redirect to /dev/null, /dev/std*, /dev/tty or
#                  /dev/fd/*, an fd duplication (`2>&1`, `>&2`), process substitution `>(…)` and a `>`
#                  inside quotes are not file writes
#   git/gh         a Bash command whose first word is git or gh
#   wait/poll      the host's background-output and monitor tools (TaskOutput, BashOutput, Monitor); a
#                  Bash command that sleeps, watches (`gh run watch`, `gh pr checks … --watch`,
#                  `tail -f`) or passes `--wait`
#   agent          spawn or message an agent: Agent, Task, SendMessage
#   no tool        a model call with no tool_use block (set by the reader, never returned here)
#   other          every other tool name (AskUserQuestion, Skill, an MCP tool, an unknown name) and
#                  every Bash command no rule above matches — counted, never dropped
#
# BASH RULE. The command is split on `&&`, `||`, `;` and newlines; the FIRST segment that runs a
# command decides. Leading `VAR=value` assignments and the words do/then/else/time/env/command/exec/
# if/while/until/!/{/( are stripped; a segment that only changes state (cd, pushd, popd, set, shopt,
# export, local, for, done, fi, esac, a `#` comment) is skipped. The first word is taken without
# quotes and path. Precedence, first match wins: wait/poll (over the WHOLE command) → tests/checks →
# git/gh → edit/write (first word, or a file write in the deciding segment) → read → look-up → other.
# So a test run or git command that redirects its output (`bash test-x.sh > log`) keeps its own kind.
#
# THIS IS A HEURISTIC. It reads command text, not intent: a `grep` of a driver script reads as a
# look-up, `cat` of a test log reads as a read, `echo` or `printf` of a status line reads as `other`,
# a `node harness.mjs` that runs an evaluation reads as `other`, and only the first command of a
# chain counts (`ls x; bash test-x.sh` is a look-up, `ls x && echo y > f` too — a write in a later
# `&&`/`;` segment is not seen). `other` stays visible as its own share so a growing unclassified
# slice is seen, never hidden.

CALL_KIND_JQ='
# the kinds below, in report column order (the reader builds its call-mix columns from this list)
def call_kinds: ["look-up", "read", "tests/checks", "edit/write", "git/gh", "wait/poll", "agent", "no tool", "other"];
def ck_in($list): . as $x | $list | any(.[]; . == $x);
def ck_strip: "^(([A-Za-z_][A-Za-z0-9_]*=(\"[^\"]*\"|\u0027[^\u0027]*\u0027|\\$\\([^)]*\\)|\\S*))\\s*|(do|then|else|time|env|command|exec|if|while|until|!|\\{|\\()\\s+)";
def ck_first_cmd:
  [ splits("&&|\\|\\||;|\n")
    | sub("^\\s+"; "")
    | until((test(ck_strip) | not) or length == 0; sub(ck_strip; ""))
    | select(length > 0)
    | select(test("^(cd|pushd|popd|set|shopt|export|local|for|done|fi|esac|#|\\}|\\))(\\s|$)") | not) ]
  | first // "";
def ck_script($r): $r | [splits("\\s+")] | map(gsub("[\"\u0027]"; "")) | map(select(length > 0 and (startswith("-") | not))) | first // "";
# a script path that names a test or check: by its file name, or a tests/ (test/) directory on its path
def ck_testpath: (sub("^.*/"; "") | test("^(test|check|validate|verify|lint|ci-local|run-tests|selftest)|(^|[-_.])tests?([-_.]|$)"; "i")) or test("(^|/)tests?/");
def ck_test($w; $path; $r):
  ($w | ck_in(["pytest","jest","vitest","mocha","bats","shellcheck","eslint","tsc","ruff","mypy","flake8","pylint","rubocop","prettier"]))
  or (($w | ck_in(["bash","sh","zsh"])) and (($r | test("^-n(\\s|$)")) or (ck_script($r) | ck_testpath)))
  or (($w | endswith(".sh")) and ($path | ck_testpath))
  or (($w | ck_in(["npm","pnpm","yarn","bun","npx"])) and ($r | test("(^|\\s)(test|lint|check|typecheck|jest|vitest|tsc|eslint)(\\s|:|$)|run\\s+(test|lint|check|typecheck)")))
  or (($w | ck_in(["go","cargo"])) and ($r | test("^(test|vet|clippy|check)(\\s|$)")))
  or ($w == "make" and ($r | test("(^|\\s)(test|check|lint)(\\s|$)")))
  or (($w | ck_in(["node","python","python3","deno"])) and ($r | test("--test|-m\\s+(pytest|unittest)|(^|\\s|/)[^\\s/]*test[^\\s/]*\\.(m?js|ts|py)(\\s|$)")));
# a deciding segment that writes a file: an unquoted >, >>, >| or &> redirect to a path that is not a
# /dev/ stream, or a `| tee` stage that names a file. Quoted text is blanked first, so `echo "a > b"` is not a write.
def ck_writes_file:
  gsub("\"[^\"]*\""; "\"\"") | gsub("\u0027[^\u0027]*\u0027"; "\u0027\u0027")
  | ([scan("(?:^|[^<>&0-9])(?:[0-9]+|&)?>[>|]?\\s*([^\\s;&|<>()]+)") | .[0] | gsub("[\"\u0027]"; "")
      | select(length > 0 and (test("^/dev/(null|std(in|out|err)|tty|fd/)") | not))] | length > 0)
    or test("\\|\\s*(sudo\\s+)?tee(\\s+-\\S+)*\\s+[^-\\s>(|;&]");
# a Bash command string -> its kind, or "" when no rule matches (call_kind then says other)
def ck_bash:
  (if type == "string" then . else "" end) as $c
  | if ($c | test("(^|[\\s;&|(])sleep\\s|gh\\s+run\\s+watch|gh\\s+pr\\s+checks[^;&|\n]*--watch|\\s--wait(\\s|$|[;&|])|tail\\s+-[fF]")) then "wait/poll"
    else ($c | ck_first_cmd) as $seg
    | ($seg | (capture("^(?<w>\\S+)\\s*(?<r>.*)$") // {w: "", r: ""})) as $p
    | ($p.w | gsub("[\"\u0027]"; "")) as $path
    | ($path | sub("^.*/"; "")) as $w
    | if ck_test($w; $path; $p.r) then "tests/checks"
      elif ($w | ck_in(["git","gh"])) then "git/gh"
      elif ($w | ck_in(["cp","mv","rm","mkdir","touch","chmod","ln","tee","patch","install"]))
        or (($w | ck_in(["sed","perl"])) and ($p.r | test("(^|\\s)-i")))
        or ($seg | ck_writes_file) then "edit/write"
      elif ($w | ck_in(["cat","head","tail","less","more","nl","bat","sed"])) then "read"
      elif ($w | ck_in(["grep","egrep","fgrep","rg","ag","ack","find","fd","ls","tree","wc","stat","file","du","which","type","jq","awk","diff","cmp","comm","realpath","readlink","basename","dirname","pwd","ps","pgrep","lsof","mdfind"])) then "look-up"
      else "" end
    end;
def call_kind:
  (if type == "object" then . else {} end) as $t
  | ($t.name | if type == "string" then . else "" end) as $n
  | (if $n == "Bash" then (($t.input | objects | .command) // "" | ck_bash) else "" end) as $bk
  | if $bk != "" then $bk
    elif ($n | ck_in(["Read","NotebookRead"])) then "read"
    elif ($n | ck_in(["Grep","Glob","LS","ToolSearch","WebSearch","WebFetch","LSP"])) then "look-up"
    elif ($n | ck_in(["Edit","MultiEdit","Write","NotebookEdit"])) then "edit/write"
    elif ($n | ck_in(["Agent","Task","SendMessage"])) then "agent"
    elif ($n | ck_in(["TaskOutput","BashOutput","Monitor"])) then "wait/poll"
    else "other" end;
'
