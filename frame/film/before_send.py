#!/usr/bin/env python3
"""Checks what the generator is about to be told, before a picture of a planned place is sent. Works for any story.

  frame tool before_send list  SHEET.md --room ROOM.json                    print the brief for listing what the earlier pictures show
  frame tool before_send brief SHEET.md --room ROOM.json --attach A.png ... print the brief for the misreading test
  frame tool before_send check SHEET.md --room ROOM.json --attach A.png ... run all three checks

must match   a fresh agent lists every built-in detail in the earlier pictures of the place, without knowing the plan. Each detail is then
             settled once in previz/places/looks/PLACE.json: "keep", with its planned parts and its words; "skip", with a reason; or
             "todo", with the views that can't be sent until it is planned. "3-7" settles a run of them. A kept detail that this view
             shows must be in the plan, in the prompt and in an attached painted picture
layout       today's grey layout of this exact view goes with every send, edits included, so nothing new is placed by words alone
misreading   a fresh agent gets only the prompt and the pictures, says what it would paint and where, and what could be read two ways.
             Where it would put things is compared with the plan in pixels. Reword the prompt to end a doubt. One that doesn't matter can
             be answered in previz/places/readings/SHEET.json: {"prompt": the SHA-256, "answers": {"1": "why either way is fine"}}

Give each brief, word for word, to a new agent that hasn't seen this work. Run: frame tool picture_check refs, as well: it checks the files themselves.
A MISS or an UNSURE exits 1. A pass doesn't mean it will obey, only that we asked clearly. Nothing here proves who wrote a report.
"""
import argparse
import hashlib
import os
import re
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.environ.get("FRAME_PROJECT") or os.getcwd()      # the person's project. Frame's own files sit beside this one
sys.path.insert(0, HERE)
import cv2
import numpy as np
import picture_check as pc
import same_place as sp
import stage

IN_VIEW = 0.0015                        # share of the picture a part must fill before this view has to get it right
PLACED = 0.08                           # how far a side of the painter's box may be from the plan, as a share of the picture's width (guess)
WORDS = 80                              # fewest words that count as reasoning
line = pc.line


def read(path):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except OSError as e:
        sys.exit("Can't read %s" % e.filename)


def prompt_of(sheet):
    m = re.search(r"^## Prompt[^\n]*\n(.*?)(?=^## |\Z)", sheet, re.M | re.S)
    text = m.group(1).strip() if m else ""
    if not text or text.startswith("None"):
        sys.exit("The sheet has no prompt, so nothing is being sent")
    return text


def has(text, words):
    """True if the text has every one of the words. 'arm|armrest' means either will do."""
    return all(re.search(r"\b(?:%s)(?:s|es)?\b" % w, text, re.I) for w in words)


def numbers(keys):
    """{"3-5": why} becomes {3: why, 4: why, 5: why}."""
    out = {}
    for k, why in keys.items():
        lo, _, hi = str(k).partition("-")
        out.update({n: why for n in range(int(lo), int(hi or lo) + 1)})
    return out


def looks_paths(place):
    base = "previz/places/looks/" + place
    return base + ".md", base + ".json"


def small(pictures, tag, names):
    """Copies with plain names, so nobody can read our opinion in them."""
    folder = os.path.join(os.path.realpath(tempfile.gettempdir()), "before_send", tag[:12])
    os.makedirs(folder, exist_ok=True)
    out = []
    for p, n in zip(pictures, names):
        img = pc.picture(os.path.join(ROOT, p))
        k = min(1, sp.WIDE / img.shape[1])
        out.append("%s/%s.jpg" % (folder, n))
        cv2.imwrite(out[-1], cv2.resize(img, None, fx=k, fy=k, interpolation=cv2.INTER_AREA), [cv2.IMWRITE_JPEG_QUALITY, 92])
    return out


# ---------------------------------------------------------------- must match

def list_brief(place, old):
    tag, out = sp.mark(old), looks_paths(place)[0]
    os.makedirs(os.path.dirname(os.path.join(ROOT, out)), exist_ok=True)
    shown = small(old, tag, ["earlier_%d" % (i + 1) for i in range(len(old))])
    return ("Someone has to build this place again so that it looks the same, and they will only have your list. The pictures show one place: %s. Look at each of them closely, enlarging parts where it helps, "
            "and at nothing else in this project: no notes, plans or other files.\n\n"
            "List every built-in thing you can see and exactly how it is made: how many pieces it has, one above the other or side by side, seams, edges, rails, posts, arms, what rests directly on what and where there is a gap, "
            "what stands next to what, materials and colours. Give each detail its own line, so that two details are never joined. Give at most 50, the ones a viewer would notice first. Leave out people, their clothes, loose things, the light and the time of day, and anything you can't really see.\n\n"
            "Use the Write tool once to write the list to %s and change no other file. The first line is copied exactly. Each line after it is one detail, numbered from 1, in this form, naming every picture where you can see it:\n\n"
            "Pictures SHA-256: %s\n1 | the thing | the detail | earlier_1, earlier_2\n\n"
            "If two pictures disagree about a detail, give each version its own line with the picture it is in. Your final message should be only the number of details.\n" % (", ".join(shown), out, tag))


def details(place, old):
    """The fresh agent's list, or why it can't be used."""
    path = looks_paths(place)[0]
    full = os.path.join(ROOT, path)
    if not os.path.isfile(full):
        return None, "nobody has listed what the %d earlier picture%s of this place show%s. Run: frame tool before_send list" % (len(old), "s" * (len(old) != 1), "s" * (len(old) == 1))
    text = read(full)
    if (re.search(r"^Pictures SHA-256: *(\w+)", text, re.M) or [0, ""])[1] != sp.mark(old):
        return None, "the list of details is out of date: a picture has changed, or there are new ones of this place"
    got = {int(n): (a.strip(), b.strip()) for n, a, b in re.findall(r"^(\d+) *\| *([^|\n]+)\|([^|\n]+)\|", text, re.M)}
    return (got, "") if got else (None, "the list of details is empty")


def must_match(place, room_name, room, old, prompt, attached):
    """Every settled detail this view shows: planned, said, and shown. Returns the ones that apply."""
    if not old:
        line("must match: the first picture of %s, so there is nothing to match yet" % place, True)
        return []
    listed, why = details(place, old)
    if listed is None:
        line("must match: " + why, False)
        return []
    path = looks_paths(place)[1]
    looks = stage.load(os.path.join(ROOT, path)) if os.path.isfile(os.path.join(ROOT, path)) else {}
    keep, skip = looks.get("keep", []), numbers(looks.get("skip", {}))
    todo = looks.get("todo", [])
    for k in keep:
        if not k.get("name") or not k.get("parts") or not k.get("words") or not k.get("details") or not k.get("shown_in"):
            sys.exit("Stopped: every kept detail in %s needs a name, details, parts, words and shown_in" % path)
    for t in todo:
        if not t.get("name") or not t.get("details") or not t.get("views"):
            sys.exit("Stopped: every detail still to do in %s needs a name, details and views" % path)
    kept = {n for k in keep + todo for n in numbers({d: "" for d in k["details"]})}
    done = kept | {n for n, w in skip.items() if len(str(w).split()) > 2}
    open_ = sorted(set(listed) - done)
    line("must match: %d of %d listed details are settled%s" % (len(listed) - len(open_), len(listed), "" if not open_ else ". Still open in %s: %s" % (
        path, "; ".join("%d %s, %s" % ((n,) + listed[n]) for n in open_[:6]))), not open_)
    for t in todo:
        if room_name in t["views"]:
            line("%s: the earlier pictures show it and the plan doesn't have it yet" % t["name"], False)
    view, apply = stage.shares(room), []
    for k in keep:
        gone = [p for p in k["parts"] if p not in room["fixed"]]
        if gone:
            line("%s: the plan doesn't have %s" % (k["name"], ", ".join(gone)), False)
            continue
        if not any(view.get(p, 0) > IN_VIEW for p in k["parts"]):
            continue                                              # not in this view
        apply.append(k)
        bad = []
        if not has(prompt, k["words"]):
            bad.append("the prompt doesn't say it (needs: %s)" % ", ".join(w.replace("|", " or ") for w in k["words"] if not has(prompt, [w])))
        if not set(k["shown_in"]) & set(attached):
            bad.append("no attached picture shows it (attach %s)" % " or ".join(k["shown_in"]))
        line("%s: %s" % (k["name"], "; ".join(bad) or "in the plan, the prompt and a picture"), not bad)
    return apply


# ---------------------------------------------------------------- layout

def layout(room_name, place, attached):
    full = lambda f: os.path.join(ROOT, f)
    ours = [f for f in attached if sp.place_of(sp.room_of_layout(f) or "") == place]
    right = [f for f in ours if sp.room_of_layout(f) == room_name]
    if not right:
        return line("layout: %s. Attach today's grey layout, so nothing is placed by words alone" % ("the layout attached is of another view" if ours else "no grey layout of this view is attached"), False)
    stale = [w for f in right for w in pc.stale_layout(full(f), pc.picture(full(f)))]
    line("layout: %s%s" % (right[0], " is " + stale[0] if stale else " is attached, and it's what the plan draws today"), not stale)


# ---------------------------------------------------------------- misreading

def reading_tag(prompt, attached):
    return hashlib.sha256((prompt + "\n" + sp.mark(attached)).encode()).hexdigest()


def reading_path(sheet):
    return "previz/places/readings/%s.md" % os.path.splitext(os.path.basename(sheet))[0]


def reading_brief(sheet, prompt, attached):
    tag, out = reading_tag(prompt, attached), reading_path(sheet)
    os.makedirs(os.path.dirname(os.path.join(ROOT, out)), exist_ok=True)
    shown = small(attached, tag, ["image_%d" % (i + 1) for i in range(len(attached))])
    return ("You are a painter who takes every instruction literally and can't ask questions. You get the pictures and the instruction below, and nothing else: open no other file in this project, because it would tell you what was meant.\n\n"
            "%s\n\nThe instruction:\n\n%s\n\n"
            "Look at the pictures first. Then plan the painting as this instruction asks for it. Write:\n\n"
            "1. One line for every separate thing you would paint, the background too, however small it is, in this form, with its box in shares of the finished picture's width and height, 0 to 1 from the top left:\n"
            "Box: name | left top right bottom\n"
            "Name it plainly, with its side if there is one on each side. Two things get two lines, and one thing gets one line, even if it is long.\n\n"
            "2. One line for every part of the instruction that another careful painter could honestly paint so differently that anyone would notice: a different number of things, a different place, shape or way of being built, or something extra or missing. "
            "Use the pictures: if a picture settles it, it isn't a doubt. Differences of taste, brushwork or shade don't count.\n"
            "Doubt: the words | what I would paint | what another painter could paint\n\n"
            "3. At least %d words on how you worked it out, and where the words and the pictures disagree, if they do.\n\n"
            "Say TWO READINGS if there is any Doubt line or the words and pictures disagree about what to paint. Otherwise say CLEAR. Don't invent doubts, and don't be kind.\n\n"
            "Use the Write tool once to write this to %s, with these two lines at the top, the first copied exactly. Change no other file. Your final message should be the verdict and the doubts.\n\n"
            "Prompt SHA-256: %s\nVerdict: CLEAR or TWO READINGS\n" % ("\n".join("Image %d: %s" % (i + 1, p) for i, p in enumerate(shown)), prompt, WORDS, out, tag))


def planned_box(what, names, part):
    ys, xs = np.where(what == names.index(part))
    H, W = what.shape
    return [xs.min() / W, ys.min() / H, (xs.max() + 1) / W, (ys.max() + 1) / H] if len(xs) else None


def misreading(sheet, room, prompt, attached, apply):
    path = os.path.join(ROOT, reading_path(sheet))
    if not os.path.isfile(path):
        return line("misreading: nobody fresh has read this prompt. Run: frame tool before_send brief", False)
    text = read(path)
    said = lambda k: (re.search(r"^\W*%s:\W*(.*?)[\s.*]*$" % k, text, re.M) or [None, ""])[1]
    if said("Prompt SHA-256") != reading_tag(prompt, attached):
        return line("misreading: the reading is out of date: the prompt or a picture has changed", False)
    if len(re.findall(r"[A-Za-z']+", text)) < WORDS:
        return line("misreading: the reading has no real reasoning", False)
    doubts = re.findall(r"^\W*Doubt: *(.+)$", text, re.M)
    boxes = [(n.strip(), [float(v) for v in b.split()]) for n, b in re.findall(r"^\W*Box: *([^|\n]+)\|((?: *[\d.]+){4}) *$", text, re.M)]
    if not boxes:
        return line("misreading: the reading doesn't say where anything goes", False)
    verdict = said("Verdict").upper()
    if verdict not in ("CLEAR", "TWO READINGS"):
        return line("misreading: no clear verdict: '%s'" % verdict[:60], False)
    path = path[:-3] + ".json"
    said = stage.load(path) if os.path.isfile(path) else {}
    answers = {int(k): v for k, v in said.get("answers", {}).items() if len(str(v).split()) > 2} if said.get("prompt") == reading_tag(prompt, attached) else {}
    left = [n for n in range(1, len(doubts) + 1) if n not in answers]
    if not doubts:
        line("misreading: %s" % ("a fresh reader found one way to read it" if verdict == "CLEAR" else "the reader says the words and pictures disagree. Read it"), verdict == "CLEAR")
    else:
        line("misreading: %d doubt%s, %d answered" % (len(doubts), "s" * (len(doubts) != 1), len(doubts) - len(left)), "unsure" if left else True)
    for n, d in enumerate(doubts, 1):
        line("  %d. %s%s" % (n, d, "  -> " + answers[n] if n in answers else ""))
    what, names = stage.seen_by(room)[0], list(room["fixed"])
    H, W = what.shape
    for k in apply:
        if "boxes" not in k:                                      # a detail with no box of its own, such as a seam
            continue
        mine = [(n, b) for n, b in boxes if has(n, k["boxes"])]
        for part in k["parts"]:
            want = planned_box(what, names, part)
            if want is None or (what == names.index(part)).mean() <= IN_VIEW:
                continue
            more = [b for b in [want] + [planned_box(what, names, n) for n in names if n.startswith(part + "_")] if b]
            whole = [min(b[0] for b in more), min(b[1] for b in more), max(b[2] for b in more), max(b[3] for b in more)]      # with its post, if it has one
            off = lambda b: min(max(abs(b[0] - w[0]), abs(b[2] - w[2]), abs(b[1] - w[1]) * H / W, abs(b[3] - w[3]) * H / W) for w in (want, whole))
            if not mine:
                line("  %s: the reader wouldn't paint one" % part, False)
                continue
            n, b = min(mine, key=lambda t: off(t[1]))
            line("  %s: the reader puts '%s' %s the plan (%.0f%% of the width out)" % (part, n, "where it is in" if off(b) <= PLACED else "somewhere else than", off(b) * 100), off(b) <= PLACED)


def main(argv=None):
    pc.misses = 0
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("what", choices=["list", "brief", "check"])
    p.add_argument("sheet")
    p.add_argument("--room", required=True)
    p.add_argument("--attach", nargs="+", default=[])
    a = p.parse_args(argv)
    sheet, room = read(a.sheet), stage.load_room(a.room)
    room_name = os.path.splitext(os.path.basename(a.room))[0]
    place = sp.place_of(room_name)
    makes = re.findall(r"^Makes:[ \t]*(\S+)", sheet.split("\n## ")[0], re.M)
    if not makes:
        sys.exit("The sheet doesn't say what it Makes")
    old = sp.earlier(os.path.join(ROOT, makes[0]), place)
    if a.what == "list":
        print(list_brief(place, old) if old else "ok      the first picture of %s, so there is nothing to list" % place)
        return 0
    attached = [sp.rel(os.path.join(ROOT, f)) for f in a.attach]
    gone = [f for f in attached if not os.path.isfile(os.path.join(ROOT, f))]
    if gone or not attached:
        sys.exit("Give the exact pictures, in order, with --attach" + (": %s isn't there" % gone[0] if gone else ""))
    prompt = prompt_of(sheet)
    if a.what == "brief":
        print(reading_brief(a.sheet, prompt, attached))
        return 0
    apply = must_match(place, room_name, room, old, prompt, attached)
    layout(room_name, place, attached)
    misreading(a.sheet, room, prompt, attached, apply)
    return pc.misses


if __name__ == "__main__":
    sys.exit(1 if main() else 0)
