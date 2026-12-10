#!/usr/bin/env bash
# test-machine-health.sh — self-test for machine-health.sh (Studio D70: one read-only sample of the machine with an
# owner per process). Every reading but the host arm comes from fixtures (a stub sysctl / vm_stat / df, a fixture
# /proc dir, a ps snapshot and a cwd file), so the result never depends on the machine running the suite.
#
# Arms (D70 AT9 in brackets):
#   (D) darwin readers: load, memory (hw.memsize, vm_stat pages, vm.swapusage), disks (df -kP) — exact numbers
#   (L) linux readers: /proc/loadavg, /proc/meminfo — exact numbers
#   (W) the disk warn level: below LOOMWRIGHT_DISK_WARN_MB ⇒ warn true and ONE disk_low warning; source env
#   (O) owners [AT9]: a lane cwd reads `lane:<run>/<L>`; a node with no terminal in a worktree reads
#       `checkout_orphan:<the worktree>`; the same process under a live `claude` ancestor reads `host_session:<pid>`;
#       a registered pid `registered:<kind>`; a process with a terminal `other`; --owner-of agrees with the document
#   (X) a comma-decimal locale (LC_ALL=de_DE.UTF-8) still emits valid JSON with the same numbers [AT9]
#   (U) unreadable readers ⇒ nulls, exit 0; --no-procs ⇒ processes.state not_sampled; usage errors exit 2
#   (H) the host [AT9]: cpus, memory total and the / volume's size match sysctl / nproc / meminfo and df
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$HERE/machine-health.sh"
[ -f "$SUT" ] || { echo "test-machine-health: $SUT not found" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "test-machine-health: FATAL: jq required" >&2; exit 1; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/machine-health-test.XXXXXX")"; tmp="$(cd "$tmp" && pwd -P)"
trap 'rm -rf "$tmp"' EXIT
unset LOOMWRIGHT_CI_CPUS LOOMWRIGHT_DISK_WARN_MB LOOMWRIGHT_KNOWN_CHECKOUTS LOOMWRIGHT_LOAD_BUSY LOOMWRIGHT_LOAD_OVERLOADED
export LOOMWRIGHT_MACHINE_STATE_DIR="$tmp/machine" LOOMWRIGHT_HOLD_RULE_FILE="$tmp/no-rule.json"

pass=0; fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
no() { fail=$((fail + 1)); echo "FAIL $1"; }
check() { if eval "$2"; then ok "$1"; else no "$1"; fi; }

# ---- stubs ----
cat > "$tmp/sysctl" <<'EOF'
#!/bin/sh
case "$2" in
  vm.loadavg) echo "{ 6.25 5.50 4.75 }" ;;
  hw.memsize) echo 17179869184 ;;
  vm.swapusage) echo "total = 2048.00M  used = 512.00M  free = 1536.00M  (encrypted)" ;;
  *) exit 1 ;;
esac
EOF
cat > "$tmp/vm_stat" <<'EOF'
#!/bin/sh
cat <<'V'
Mach Virtual Memory Statistics: (page size of 16384 bytes)
Pages free:                                6400.
Pages active:                            400000.
Pages inactive:                           25600.
Pages speculative:                         1600.
Pages occupied by compressor:             64000.
V
EOF
cat > "$tmp/df" <<'EOF'
#!/bin/sh
echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
case "$2" in
  */bigdisk*) echo "/dev/disk9 209715200 104857600 104857600 50% /Volumes/Big Disk" ;;
  *) echo "/dev/disk1 104857600 99614720 5242880 95% /" ;;
esac
EOF
cat > "$tmp/load" <<'EOF'
#!/bin/sh
echo '{"load1":6.25,"cpus":4,"load_per_cpu":1.56,"mem_pressure":"ok","mem_source":"fixture","state":"ok","busy_at":8,"overloaded_at":12}'
EOF
chmod +x "$tmp"/sysctl "$tmp"/vm_stat "$tmp"/df "$tmp"/load
mkdir -p "$tmp/proc"
printf '2.50 2.00 1.50 3/400 9999\n' > "$tmp/proc/loadavg"
printf 'MemTotal:        8388608 kB\nMemFree:          524288 kB\nMemAvailable:    2097152 kB\nSwapTotal:       1048576 kB\nSwapFree:         786432 kB\n' > "$tmp/proc/meminfo"
mkdir -p "$tmp/bigdisk"
FIX=(LOOMWRIGHT_MH_SYSCTL="$tmp/sysctl" LOOMWRIGHT_MH_VM_STAT="$tmp/vm_stat" LOOMWRIGHT_MH_DF="$tmp/df"
     LOOMWRIGHT_MH_PROC="$tmp/proc" LOOMWRIGHT_MACHINE_LOAD_CMD="$tmp/load")
mh() { env "${FIX[@]}" bash "$SUT" "$@"; }

echo "(D) darwin readers"
js="$(LOOMWRIGHT_MH_OS=darwin mh --json --no-procs --disk "$tmp/bigdisk")"; rc=$?
check "D1 exit 0, ONE JSON object, schema_version 1, os darwin" '[ "$rc" = 0 ] && [ "$(jq -c "[.schema_version, .os]" <<<"$js")" = "[1,\"darwin\"]" ]'
check "D2 load from vm.loadavg" '[ "$(jq -c ".load" <<<"$js")" = "{\"load1\":6.25,\"load5\":5.5,\"load15\":4.75}" ]'
check "D3 memory: total 16384, free 100, available 525, compressed 1000, swap 512/2048 MB" \
  '[ "$(jq -c "[.memory.total_mb, .memory.free_mb, .memory.available_mb, .memory.compressed_mb, .memory.swap_used_mb, .memory.swap_total_mb]" <<<"$js")" = "[16384,100,525,1000,512,2048]" ]'
check "D4 cpus and the pressure come from machine-load.sh (admission verbatim)" \
  '[ "$(jq -c "[.cpus, .memory.pressure, .admission.state, .thresholds.admission.busy_at]" <<<"$js")" = "[4,\"ok\",\"ok\",8]" ]'
check "D5 disks: / (102400 MB, 5120 free, 95%) and a mount with a space, each with its paths" \
  '[ "$(jq -c "[.disks[] | [.mount, .total_mb, .free_mb, .used_pct]] | sort" <<<"$js")" = "[[\"/\",102400,5120,95],[\"/Volumes/Big Disk\",204800,102400,50]]" ] && [ "$(jq -r ".disks[] | select(.mount == \"/Volumes/Big Disk\") | .paths[0]" <<<"$js")" = "$tmp/bigdisk" ]'

echo "(L) linux readers"
js="$(LOOMWRIGHT_MH_OS=linux mh --json --no-procs)"
check "L1 load from /proc/loadavg" '[ "$(jq -c ".load" <<<"$js")" = "{\"load1\":2.5,\"load5\":2,\"load15\":1.5}" ]'
check "L2 memory from /proc/meminfo: total 8192, free 512, available 2048, swap 256/1024, compressed null" \
  '[ "$(jq -c "[.memory.total_mb, .memory.free_mb, .memory.available_mb, .memory.swap_used_mb, .memory.swap_total_mb, .memory.compressed_mb]" <<<"$js")" = "[8192,512,2048,256,1024,null]" ]'

js="$(LOOMWRIGHT_MH_OS=freebsd mh --json --no-procs)"; rc=$?
check "L3 a third OS reads os other, exit 0, load and memory null" '[ "$rc" = 0 ] && [ "$(jq -c "[.os, .load.load1, .memory.total_mb]" <<<"$js")" = "[\"other\",null,null]" ]'

echo "(W) the disk warn level"
js="$(LOOMWRIGHT_MH_OS=darwin mh --json --no-procs --disk "$tmp/bigdisk")"
check "W1 default 10240 MB: / warns, the big disk does not; ONE disk_low warning; source loomwright_default" \
  '[ "$(jq -c "[([.disks[] | select(.warn) | .mount]), .warnings, .thresholds.disk_warn_mb]" <<<"$js")" = "[[\"/\"],[\"disk_low / free=5120MB below 10240MB\"],{\"value\":10240,\"source\":\"loomwright_default\"}]" ]'
js="$(LOOMWRIGHT_DISK_WARN_MB=1000 LOOMWRIGHT_MH_OS=darwin mh --json --no-procs)"
check "W2 LOOMWRIGHT_DISK_WARN_MB=1000 ⇒ no warning, source env" '[ "$(jq -c "[.warnings, .thresholds.disk_warn_mb.source]" <<<"$js")" = "[[],\"env\"]" ]'

echo "(O) owners"
C="$tmp/proj"; git init -q "$C"; (cd "$C" && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init)
git -C "$C" worktree add -q "$tmp/proj-wt" -b wt 2>/dev/null
mkdir -p "$C/.supervisor/automate" "$tmp/proj-lanes/run1/L1" "$C/web"
printf 'L1\t%s\tx.md\trun1-L1\t-\t-\t-\trunning\t-\t-\n' "$tmp/proj-lanes/run1/L1" > "$C/.supervisor/automate/run1.lanes"
LS="Mon Dec  7 10:00:00 2026"
cat > "$tmp/ps" <<EOF
  100     1 $LS     01:00:00  1.0  2048 ??       /Applications/Claude Code.app/Contents/MacOS/claude --print
  200   100 $LS     01:00:00  5.0 10240 ??       node child.js
  300     1 $LS     02:00:00 50.0 40960 ??       node server.js
  400     1 $LS  1-00:00:00  0.5  1024 ??       node w.js
  500     1 $LS        10:00  0.1   512 ??       sleep 600
  600     1 $LS        10:00  0.1   512 ttys001  vim notes.md
  700     1 $LS        10:00  0.1   512 ??       node reg.js
  800   300 $LS        05:00 20.0 20480 ??       node worker.js
EOF
printf '100\t/\n200\t%s/web\n300\t%s/web\n400\t%s\n500\t%s/sub\n600\t%s\n700\t%s\n800\t%s/web\n' \
  "$C" "$C" "$tmp/proj-wt" "$tmp/proj-lanes/run1/L1" "$C" "$C" "$C" > "$tmp/cwd"
printf '# id\tkind\tpid\tage\tclass\tevidence\nx-1\tlane\t700\t-\trunning\t-\n' > "$tmp/reg"
OWN=(LOOMWRIGHT_MH_PS_SNAPSHOT="$tmp/ps" LOOMWRIGHT_MH_CWD_FILE="$tmp/cwd" LOOMWRIGHT_MH_REGISTRY_LIST="$tmp/reg")
js="$(env "${OWN[@]}" LOOMWRIGHT_MH_OS=darwin "${FIX[@]}" bash "$SUT" --json --top 20 --root "$C")"
own() { jq -r --argjson p "$1" '[.top.by_cpu[] | select(.pid == $p) | .owner] | first // "absent"' <<<"$js"; }
check "O1 a process whose cwd is below a lane path reads lane:run1/L1" '[ "$(own 500)" = "lane:run1/L1" ]'
check "O2 a node with no terminal in the checkout reads checkout_orphan:<checkout>" '[ "$(own 300)" = "checkout_orphan:$C" ]'
check "O3 a node with no terminal in a linked worktree reads checkout_orphan:<the worktree>" '[ "$(own 400)" = "checkout_orphan:$tmp/proj-wt" ]'
check "O4 the same kind of process under a live claude (path with a space) reads host_session:100" '[ "$(own 200)" = "host_session:100" ]'
check "O5 a registered pid reads registered:lane" '[ "$(own 700)" = "registered:lane" ]'
check "O6 a process with a terminal reads other" '[ "$(own 600)" = "other" ]'
check "O7 a child of an orphan is an orphan too (its own cwd decides)" '[ "$(own 800)" = "checkout_orphan:$C" ]'
check "O8 orphans lists exactly the three checkout orphans, with etime_s and cmd_hash" \
  '[ "$(jq -c "[.orphans[] | .pid] | sort" <<<"$js")" = "[300,400,800]" ] && [ "$(jq -r ".orphans[] | select(.pid == 400) | .etime_s" <<<"$js")" = 86400 ] && jq -e ".orphans | all(.cmd_hash | startswith(\"sha1:\") or startswith(\"cksum:\"))" >/dev/null <<<"$js"'
check "O9 top.by_cpu is sorted by cpu, by_rss by rss" \
  '[ "$(jq -c "[.top.by_cpu[0].pid, .top.by_rss[0].pid]" <<<"$js")" = "[300,300]" ] && [ "$(jq -r ".processes.state" <<<"$js")" = ok ]'
o="$(env "${OWN[@]}" LOOMWRIGHT_MH_OS=darwin "${FIX[@]}" bash "$SUT" --owner-of 300 --root "$C")"
check "O10 --owner-of prints owner, lstart and the same cmd_hash as the document" \
  '[ "$o" = "checkout_orphan:$C${TAB:=	}$(printf "%s" "$LS" | tr -s " ")$TAB$(jq -r ".orphans[] | select(.pid == 300) | .cmd_hash" <<<"$js")" ]'
check "O11 --owner-of a pid that is not running prints nothing" '[ -z "$(env "${OWN[@]}" bash "$SUT" --owner-of 99999 --root "$C")" ]'

echo "(X) a comma-decimal locale"
jsde="$(env LC_ALL=de_DE.UTF-8 LANG=de_DE.UTF-8 "${OWN[@]}" LOOMWRIGHT_MH_OS=darwin "${FIX[@]}" bash "$SUT" --json --top 20 --root "$C")"
check "X1 under de_DE the output is valid JSON with the same numbers" \
  'jq -e . >/dev/null 2>&1 <<<"$jsde" && [ "$(jq -c "[.load, .memory.total_mb, .top.by_cpu[0].cpu_pct]" <<<"$jsde")" = "$(jq -c "[.load, .memory.total_mb, .top.by_cpu[0].cpu_pct]" <<<"$js")" ]'

echo "(U) unreadable readers and usage"
js="$(LOOMWRIGHT_MH_OS=darwin LOOMWRIGHT_MH_SYSCTL="$tmp/none" LOOMWRIGHT_MH_VM_STAT="$tmp/none" LOOMWRIGHT_MH_DF="$tmp/none" LOOMWRIGHT_MACHINE_LOAD_CMD="$tmp/none" bash "$SUT" --json)"; rc=$?
check "U1 nothing readable ⇒ exit 0, nulls, no disks, admission null, processes skipped (hermetic)" \
  '[ "$rc" = 0 ] && [ "$(jq -c "[.load.load1, .memory.total_mb, (.disks | length), .admission, .cpus, .processes.state]" <<<"$js")" = "[null,null,0,null,null,\"skipped\"]" ]'
check "U2 --no-procs ⇒ processes.state not_sampled" '[ "$(LOOMWRIGHT_MH_OS=linux mh --json --no-procs | jq -r .processes.state)" = not_sampled ]'
bash "$SUT" >/dev/null 2>&1; r1=$?; bash "$SUT" --json --bogus >/dev/null 2>&1; r2=$?; bash "$SUT" --owner-of x >/dev/null 2>&1; r3=$?
check "U3 no --json, an unknown flag and a bad --owner-of exit 2" '[ "$r1$r2$r3" = 222 ]'
check "U4 it never signals a process (code lines)" '[ -z "$(grep -v "^[[:space:]]*#" "$SUT" | grep -E "kill -(STOP|TERM|KILL|CONT|9)|pkill|killall")" ]'

echo "(H) the host"
js="$(env -u HERMETIC_TEST_ENV bash "$SUT" --json --no-procs)"; rc=$?
case "$(uname -s)" in
  Darwin)
    check "H1 darwin: cpus = sysctl hw.logicalcpu or hw.ncpu" '[ "$rc" = 0 ] && { [ "$(jq -r .cpus <<<"$js")" = "$(sysctl -n hw.logicalcpu 2>/dev/null)" ] || [ "$(jq -r .cpus <<<"$js")" = "$(sysctl -n hw.ncpu 2>/dev/null)" ]; }'
    check "H2 darwin: memory total = sysctl hw.memsize" '[ "$(jq -r .memory.total_mb <<<"$js")" = "$(( $(sysctl -n hw.memsize) / 1048576 ))" ]' ;;
  Linux)
    check "H1 linux: cpus = nproc (or getconf)" '[ "$rc" = 0 ] && { [ "$(jq -r .cpus <<<"$js")" = "$(nproc 2>/dev/null)" ] || [ "$(jq -r .cpus <<<"$js")" = "$(getconf _NPROCESSORS_ONLN 2>/dev/null)" ]; }'
    check "H2 linux: memory total = /proc/meminfo MemTotal" '[ "$(jq -r .memory.total_mb <<<"$js")" = "$(awk "/^MemTotal:/ { printf \"%.0f\", \$2 / 1024 }" /proc/meminfo)" ]' ;;
  *) ok "H1/H2 skipped on $(uname -s)" ;;
esac
dft="$(df -kP / | awk 'NR == 2 { printf "%.0f", $2 / 1024 }')"
check "H3 the / volume's total_mb = df -kP /" '[ "$(jq -r --arg m "$(df -kP / | awk "NR == 2 { print \$6 }")" "[.disks[] | select(.mount == \$m) | .total_mb] | first" <<<"$js")" = "$dft" ]'
check "H4 the host document is valid JSON under de_DE too" 'LC_ALL=de_DE.UTF-8 env -u HERMETIC_TEST_ENV bash "$SUT" --json --no-procs | jq -e ".schema_version == 1" >/dev/null'

echo "test-machine-health: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
