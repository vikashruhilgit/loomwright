"""What the person has said about a picture, read from every story in the project."""
import glob
import hashlib
import json
import os


def _each(root, name):
    for path in sorted(glob.glob(os.path.join(root, "stories", "*", name))):
        try:
            with open(path, encoding="utf-8") as f:
                yield json.load(f)
        except (OSError, ValueError):
            continue


def state(root, path):
    """'approved', 'changed' since it was approved, 'rejected', or None if nobody has said."""
    path = path.replace(os.sep, "/")
    marks = [a["files"][path] for d in _each(root, "approvals.json") for a in d.values() if path in a.get("files", {})]
    if marks:
        with open(os.path.join(root, path), "rb") as f:
            return "approved" if hashlib.sha256(f.read()).hexdigest() in marks else "changed"
    takes = [t["result"] for d in _each(root, "shots.json") for s in d.values() for t in s.get("takes", []) if t.get("file") == path]
    return "rejected" if takes and takes[-1] == "rejected" else None
