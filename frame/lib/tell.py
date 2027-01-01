"""What is in this folder, as JSON for other programs. It only reads: nothing is changed, drawn or sent.

status() is quick, because it's asked often. A film's slow checks aren't run for it: an earlier answer about the very same files is used, or the
check is named in 'not_checked'. show() runs them, unless it's asked to be quick.
"""
import datetime
import glob
import os
import re
import sys

import job
from answer import FORMAT
from common import Stop, need, sha

WHO = {"you": "working", "person": "waiting", "done": "done"}


def studio():
    """The film side. It works on the folder it was started in."""
    sys.path.append(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "film"))
    import studio as s
    s.ROOT = os.environ.get("FRAME_PROJECT") or os.getcwd()
    return s


def changed(files):
    t = [os.path.getmtime(f) for f in files if os.path.isfile(f)]
    return datetime.datetime.fromtimestamp(max(t), datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ") if t else None


def there():
    """Every project here: (name, type of thing, its files)."""
    jobs = {os.path.basename(os.path.dirname(f)) for n in ("state", "request") for f in glob.glob(os.path.join("frame-work", "*", n + ".json"))}
    root = os.environ.get("FRAME_PROJECT") or ""
    films = {os.path.basename(os.path.dirname(f)) for f in glob.glob(os.path.join(root, "stories", "*", "project.json"))}
    return [(n, "request", glob.glob(os.path.join("frame-work", glob.escape(n), "*.json"))) for n in sorted(jobs)] + [
        (n, "film", [f for e in ("json", "md") for f in glob.glob(os.path.join(root, "stories", glob.escape(n), "*." + e))]) for n in sorted(films)]


def safely(row, files, read):
    """One broken project is an entry with an error, and doesn't stop the rest."""
    row = dict(row, changed=changed(files))
    try:
        return dict(row, **read())
    except SystemExit as e:
        why = str(e)
    except Stop as e:
        why = str(e)
    except Exception as e:                                        # its files can be edited by hand, so anything can be wrong with them
        why = "its files can't be read: %s: %s" % (type(e).__name__, e)
    return dict(row, who="broken", step=None, do=None, error=re.sub(r"^Stopped: ", "", why))


def status():
    rows = []
    for name, sort, files in there():
        rows.append(safely({"name": name, "type": "film" if sort == "film" else None}, files, (lambda: film_row(name)[1]) if sort == "film" else (lambda: job_row(name)[1])))
    return {"format": FORMAT, "ok": True, "projects": rows}


def show(name, sort="", quick=False):
    found = [(s, f) for n, s, f in there() if n == name and sort in ("", s)]
    need(found, "there is no project called %s here" % name)
    need(len(found) == 1, "%s is both a request and a film. Say which, with --type request or --type film" % name)
    sort, files = found[0]
    d = safely({"name": name, "type": "film" if sort == "film" else None}, files, (lambda: film(name, quick)) if sort == "film" else (lambda: request(name)))
    return dict({"format": FORMAT, "ok": "error" not in d}, **d)


# ---------------------------------------------------------------- a picture, clip or GIF

def job_row(name):
    j = job.Job(name).open()
    who, do = j.where()
    stage = j.stage() or j.stages()[-1]
    def face(stage):
        """The version to show for a step: the approved one, or the best, or the newest."""
        have = [k for k in j.versions(stage) if k not in j.state["rejected"] and os.path.isfile(j.path(k))]
        a = j.state["approved"].get(stage)
        v = a["version"] if a and a["version"] in have else None
        if have and not v:                                        # best() reads every file, so it's asked only when it's needed
            best = j.best(stage)
            v = best if best in have else have[-1]
        return (j.path(v), j.state["versions"][v]["sha"]) if v else (None, None)
    (still, still_sha), (clip, clip_sha) = face("still"), face("move")
    done, out = j.state.get("done"), j.result()
    return j, {"type": j.ask["kind"], "who": WHO[who], "step": stage, "do": do, "picture": still, "picture_sha": still_sha, "clip": clip, "clip_sha": clip_sha,
               "finished": {"file": out, "sha": done["sha"], "current": do == "done"} if done and os.path.isfile(out) else None, "not_checked": []}


def request(name):
    j, d = job_row(name)
    a, st = j.ask, j.state
    d.update(words=a["words"], request={k: v for k, v in a.items() if k not in ("kind", "words", "must", "never", "moves", "assumed")},
             list=[{"id": i, "sort": {"m": "must", "n": "never", "a": "moves"}[i[0]], "text": t} for i, t in j.items("move")], assumed=a["assumed"], faults=j.faults(),
             agreed={"words": st["agreed"]["words"], "current": st["agreed"]["mark"] == j.mark()} if st["agreed"] else None)
    now = j.stage()
    d["stages"] = [{"name": s, "state": "open" if s == now else "approved" if s in st["approved"] and (not now or j.stages().index(s) < j.stages().index(now)) else "later"} for s in j.stages()]
    wait = [v for s in j.stages() for v in j.waiting(s)]
    d["versions"] = [{"id": k, "stage": v["stage"], "file": j.path(k), "sha": v["sha"], "unchanged": j.whole(k), "maker": v.get("maker") or None, "note": v["note"], "fixed_from": v["parent"],
                      "fixes": v.get("aim"), "boxes": v.get("boxes", []), "rejected": k in st["rejected"], "why_rejected": v.get("why") if k in st["rejected"] else None, "waiting_for_viewer": k in wait,
                      "answers": [{"id": i, "answer": r[0], "saw": r[1]} for i, r in v["seen"]["answers"].items()] if v["seen"] else None, "extra": v["seen"]["extra"] if v["seen"] else [], "measured": v["plain"]}
                     for k, v in st["versions"].items()]
    d["best"] = j.best(now or j.stages()[-1])
    d["approvals"] = [{"stage": s, "version": x["version"], "sha": st["versions"][x["version"]]["sha"], "words": x["words"], "accepted": x["accepted"], "current": j.whole(x["version"])} for s, x in st["approved"].items()]
    return d


# ---------------------------------------------------------------- a film

def mark(s, f):
    return sha(s.full(f)) if f and os.path.isfile(s.full(f)) else None


def film_row(name, quick=True):
    s = studio()
    p = s.Project(name)
    p.quick, p.remember = quick, False
    step, faults, notes = p.step()
    who, do, shot, file = s.where(p, step, faults)
    shots = [(n, p.shots.get(n, {})) for n, _ in p.script_shots()]
    faces = [x["picture"] for _, x in shots if x.get("picture")] + re.findall(r"`([^`\s]+\.(?:png|jpe?g|webp))`", s.text_of(p.at("look.md")))
    face = next((f for f in faces if os.path.isfile(s.full(f))), None)
    whole = mark(s, p.film)
    clip = file if file and s.kind_of(file) == "clip" and os.path.isfile(s.full(file)) else None
    if shot and clip != p.shots.get(shot, {}).get("clip"):        # a rejected one keeps its file, under the name the next one will get
        clip = None
    row = {"type": "film", "who": WHO[who], "step": step, "do": do, "picture": face, "picture_sha": mark(s, face), "clip": clip, "clip_sha": whole if clip == p.film else mark(s, clip),
           "finished": {"file": p.film, "sha": whole, "current": not step} if whole else None, "not_checked": sorted(set(p.late))}
    return (s, p, shots, shot, file, faults, notes), row


def film(name, quick):
    (s, p, shots, shot, file, faults, notes), d = film_row(name, quick)
    now = s.NAMES.index(d["step"]) if d["step"] else len(s.STEPS)

    def made(x, k):
        f = x.get(k)
        if not f:
            return None
        ok = p.approved(f) if mark(s, f) else "%s is gone" % f
        ready = p.not_ready(f) if mark(s, f) and ok is not True else None
        return {"file": f, "sha": mark(s, f), "approved": ok is True, "why_not": None if ok is True else ready[1] if ready else ok,
                "found": p.found(f, ("MISS", "can't")), "unsure": p.found(f, ("UNSURE",))}
    d["film"] = {k: p.d.get(k) for k in ("title", "kind", "style", "seconds", "format", "quality")}
    d["steps"] = [{"name": n, "number": i + 1, "goal": goal, "state": "done" if i < now else "open" if i == now else "later"} for i, (n, _, goal) in enumerate(s.STEPS)]
    d.update(missing=faults, notes=[re.sub(r"^Note: ", "", x) for x in notes], asks={"shot": shot, "file": file, "sha": mark(s, file)} if file or shot else None)
    cut = p.files("roughcut")[0]
    d["rough_cut"] = {"file": cut, "sha": mark(s, cut), "current": not p.old_cut()} if mark(s, cut) else None
    d["shots"] = [{"shot": n, "route": x.get("route"), "picture": made(x, "picture"), "clip": made(x, "clip"),
                   "tries": [{k: t.get(k) for k in ("kind", "file", "tool", "result", "why", "date")} for t in x.get("takes", [])]} for n, x in shots]
    d["approvals"] = [{"thing": k, "words": a["words"], "date": a.get("date"), "files": a["files"], "accepted": a.get("even_so", []),
                       "current": p.approved(k, p.files(k) if k in s.NAMES else None) is True} for k, a in p.ok.items()]
    d["not_checked"] = sorted(set(p.late))
    return d
