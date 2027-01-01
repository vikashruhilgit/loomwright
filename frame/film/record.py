"""What the person has said about a picture, read from every story in the project."""
import glob
import hashlib
import json
import os


def _load(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def rejections(shots, path):
    """How often a file was rejected in one story. An approval only counts until the next one."""
    return sum(t.get("file") == path and t.get("result") == "rejected" for s in shots.values() for t in s.get("takes", []))


def state(root, path):
    """'approved', 'changed' since it was approved, 'rejected', or None if nobody has said."""
    path, marks = path.replace(os.sep, "/"), []
    for story in sorted(glob.glob(os.path.join(root, "stories", "*"))):
        n = rejections(_load(os.path.join(story, "shots.json")), path)
        marks += [a["files"][path] for k, a in _load(os.path.join(story, "approvals.json")).items() if path in a.get("files", {}) and (k != path or a.get("rejections", n) == n)]
    if marks:
        with open(os.path.join(root, path), "rb") as f:
            return "approved" if hashlib.sha256(f.read()).hexdigest() in marks else "changed"
    takes = [t["result"] for p in sorted(glob.glob(os.path.join(root, "stories", "*", "shots.json"))) for s in _load(p).values() for t in s.get("takes", []) if t.get("file") == path]
    return "rejected" if takes and takes[-1] == "rejected" else None
