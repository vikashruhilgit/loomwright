"""Asks the quick status every time a test asks what is next. The two have to agree, and the quick one may not run a check or change a file."""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "lib"))
import tell

wrong, asked, late = [], [], []


def same(studio, n, name="kite"):
    os.environ["FRAME_PROJECT"] = studio.ROOT
    real, before = studio.tool, files(studio.ROOT)
    studio.tool = lambda *a: wrong.append("the quick status ran %s" % (a,)) or (True, "")
    try:
        r = tell.safely({}, [], lambda: tell.film_row(name)[1])
    finally:
        studio.tool = real
    asked.append(r["do"])
    for f, mark in ((r["picture"], r["picture_sha"]), ((r["finished"] or {}).get("file"), (r["finished"] or {}).get("sha"))) if r["who"] != "broken" else ():
        if (f and tell.sha(os.path.join(studio.ROOT, f))) != mark:
            wrong.append(("the sha of %s" % f, r))
    if n["finished"] and not (r["finished"] and r["finished"]["current"]):
        wrong.append(("a finished film isn't named", r))
    late.extend(r.get("not_checked", ["broken"]))
    want = (n.get("step"), "done" if n["finished"] else "waiting" if n["needs_the_person"] else "working")
    got = (r["step"], "working" if r["do"] == "make" else r["who"])        # for 'make' the person is asked first, which next says in its guide
    if got != want or files(studio.ROOT) != before:
        wrong.append((want, r, n["do"] if "do" in n else ""))


def files(root):
    return {os.path.join(a, f): os.stat(os.path.join(a, f)).st_mtime_ns for a, _, fs in os.walk(root) for f in fs}
