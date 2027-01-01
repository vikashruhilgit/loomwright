#!/usr/bin/env bash
# Frame's own gate: the version matches everywhere, then every rule is tried.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
python3 - "$here" <<'PY' || exit 1
import json, os, re, sys
d = sys.argv[1]
p = json.load(open(os.path.join(d, ".claude-plugin", "plugin.json")))
top = re.search(r"^## (\d+\.\d+\.\d+) — \d{4}-\d\d-\d\d", open(os.path.join(d, "CHANGELOG.md"), encoding="utf-8").read(), re.M)
m = os.path.join(os.path.dirname(d), ".claude-plugin", "marketplace.json")
rows = [x for x in json.load(open(m))["plugins"] if x["name"] == "frame"] if os.path.isfile(m) else [p]
ok = bool(top) and len(rows) == 1 and top[1] == p["version"] == rows[0]["version"] and rows[0]["description"] == p["description"] and len(p["description"]) <= 600
print("ok    version %s everywhere" % p["version"] if ok else "FAIL  plugin.json, CHANGELOG.md and marketplace.json don't agree, or the description is too long")
sys.exit(not ok)
PY
bad=0
python3 "$here/tests/test_frame.py" || bad=1
python3 "$here/tests/test_send.py" || bad=1
python3 "$here/tests/test_folder.py" || bad=1
for t in "$here"/tests/film/test_*.py; do
  name="$(basename "$t" .py)"
  # these need the Mac's own voices or its face finder. test_picture skips its own Mac parts and runs the rest
  if [ "$(uname)" != Darwin ] && case "$name" in test_rough|test_studio|test_lips) true ;; *) false ;; esac; then echo "skip  $name: Mac only"; continue; fi
  if out="$(python3 "$t" 2>&1)"; then echo "ok    film: $name"; else echo "FAIL  film: $name"; printf '%s\n' "$out" | grep -v '^ok'; bad=1; fi
done
exit "$bad"
