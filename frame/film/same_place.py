#!/usr/bin/env python3
"""Asks someone fresh whether a new picture shows the same place as the earlier ones. Works for any story.

  frame tool same_place brief PICTURE --room ROOM.json      shrink the pictures and print the reviewer's whole brief
  frame tool same_place check PICTURE --room ROOM.json      is there a review of exactly these pictures, and what did it say?

Run it after a picture is painted and before the user sees it. Give the brief, word for word, to a new agent that hasn't seen this work.
The earlier pictures are found, not chosen: every picture a reality sheet makes, if its room belongs to the same place.
The room check only knows the plan. This is for what nobody planned for, so it asks what is there before it asks what differs.

A MISS or an UNSURE exits 1. Unlike the reality gate, nothing here proves who wrote the review. The user still decides.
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
import record
import stage

WIDE, WORDS = 1280, 120                 # width the reviewer sees, and the fewest words that count as reasoning
MOST = 6                                # newest earlier pictures to show, to keep the review cheap
VERDICTS = {"same place": True, "same place, with differences": "unsure", "not the same place": False, "can't tell": "unsure"}


def rel(path):
    return os.path.relpath(os.path.realpath(path), os.path.realpath(ROOT)).replace(os.sep, "/")


def place_of(room, seen=()):
    """The place a room file belongs to. A room with no place file is a place of its own."""
    path = os.path.join(ROOT, "previz", "rooms", room + ".json")
    if not os.path.isfile(path):
        return None
    if room in seen:
        sys.exit("Stopped: these rooms only point at each other with same_as: %s" % ", ".join(seen))
    r = stage.load(path)
    return place_of(r["same_as"], seen + (room,)) if "same_as" in r else r.get("place", room)


def sheets():
    """What each reality sheet starts from and what it makes."""
    for base, _, files in os.walk(os.path.join(ROOT, "episodes")):
        for f in sorted(files) if os.path.basename(base) == "reality" else []:
            if f.endswith(".md") and not f.endswith(".steps.md"):
                with open(os.path.join(base, f), encoding="utf-8") as h:
                    head = h.read().split("\n## ")[0]
                yield [[v for v in re.findall(r"^%s:[ \t]*(\S+)" % k, head, re.M) if v != "none"] for k in ("Frame", "Makes")]


def room_of_layout(path):
    base = os.path.splitext(os.path.basename(path))[0]
    scene = os.path.join(ROOT, "previz", "scenes", base + ".json")
    if os.path.dirname(path) != "previz/layouts":
        return None
    return stage.load(scene).get("room") if os.path.isfile(scene) else re.sub(r"_blockout$", "", base)


def earlier(picture, place):
    """Every finished picture of this place, following each sheet from its layout to what it made."""
    todo, where = list(sheets()), {}
    for _ in range(len(todo) + 1):                               # a picture made from a picture of the place is of the place too
        for uses, made in todo:
            for u in uses:
                p = where.get(u) or place_of(room_of_layout(u) or "")
                if p:
                    where.update({m: p for m in made})
    got = [m for m, p in where.items() if p == place and m != rel(picture) and re.search(r"\.(png|jpe?g|webp)$", m, re.I) and os.path.isfile(os.path.join(ROOT, m)) and record.state(ROOT, m) != "rejected"]
    return sorted(sorted(got, key=lambda m: os.path.getmtime(os.path.join(ROOT, m)), reverse=True)[:MOST])      # by name, so copying the project doesn't change the order


def mark(pictures):
    h = hashlib.sha256()
    for p in pictures:
        with open(os.path.join(ROOT, p), "rb") as f:
            h.update(hashlib.sha256(f.read()).digest())
    return h.hexdigest()


def report_path(place, picture):
    return "previz/places/reviews/%s/%s.md" % (place, os.path.splitext(os.path.basename(picture))[0])


def brief(picture, place, old):
    tag = mark([rel(picture)] + old)
    folder = os.path.join(os.path.realpath(tempfile.gettempdir()), "same_place", tag[:12])        # plain names, so the reviewer can't read our opinion in them
    os.makedirs(folder, exist_ok=True)
    shown = []
    for i, p in enumerate([rel(picture)] + old):
        img = cv2.imread(os.path.join(ROOT, p))
        if img is None:
            sys.exit("Can't read %s" % p)
        k = min(1, WIDE / img.shape[1])
        shown.append("%s/%s.jpg" % (folder, "new" if i == 0 else "earlier_%d" % i))
        cv2.imwrite(shown[-1], cv2.resize(img, None, fx=k, fy=k, interpolation=cv2.INTER_AREA), [cv2.IMWRITE_JPEG_QUALITY, 90])
    out = report_path(place, picture)
    os.makedirs(os.path.dirname(os.path.join(ROOT, out)), exist_ok=True)
    return ("You are checking continuity for a film. All these pictures are meant to be the same place, seen from different spots. Nobody knows yet whether they are. "
            "New picture: %s. Earlier pictures: %s. Look at each one, and at nothing else in this project: no notes, plans or other files, because they would tell you what to expect.\n\n"
            "First, for each picture on its own, write down what you can see: what kind of space it is, what closes it in on each side, behind and above, how far it goes on past the nearest furniture, "
            "what openings it has and where, the furniture and how it is built, the materials and colours, and the lamps. Say \"can't see\" where the picture doesn't show it.\n\n"
            "Then compare the new picture with the earlier ones, one item at a time. Work out where each camera must be standing. If one real place could look like all of these from those spots, it isn't a difference. "
            "Nor is the time of day, the people, or anything loose that a person could have moved. A wall, opening, ceiling, fixed seat or built-in thing that can't be true in both is a difference. "
            "Sort what you find into three groups. A: a different place, because something that shapes the space is there in one and can't be in the other, such as a wall, an opening, a ceiling, a row of fixed seats, or how open or closed it is. "
            "B: the same place drawn inconsistently, because the same features are there but one has moved, changed size or proportion, or is made differently, or a fitting such as a lamp doesn't agree. C: too small for a viewer to notice.\n\n"
            "Say NOT THE SAME PLACE if anything in group A is real. Say SAME PLACE, WITH DIFFERENCES if A is empty and B isn't. Say SAME PLACE if both are empty. Say CAN'T TELL if the pictures don't overlap enough to know. Don't be kind, and don't guess.\n\n"
            "Use the Write tool once to write at least %d words to %s, with these two lines at the top, the first copied exactly. Change no other file. Your final message should be the verdict and the differences, in a few lines.\n\n"
            "Pictures SHA-256: %s\nVerdict: one of the four above\n"
            % (shown[0], ", ".join(shown[1:]), WORDS, out, tag))


def check(picture, place, old):
    """True, False or 'unsure', and what to say."""
    out = report_path(place, picture)
    if not os.path.isfile(os.path.join(ROOT, out)):
        return False, "nobody has compared this with the %d earlier picture%s of the place. Run: frame tool same_place brief" % (len(old), "s" * (len(old) != 1))
    with open(os.path.join(ROOT, out), encoding="utf-8") as f:
        text = f.read().replace("’", "'")
    line = lambda k: (re.search(r"^\W*%s:\W*(.*?)[\s.*]*$" % k, text, re.M) or [None, ""])[1]
    if line("Pictures SHA-256") != mark([rel(picture)] + old):
        return False, "the review is out of date: a picture has changed, or there are new ones of this place"
    if len(re.findall(r"[A-Za-z']+", text)) < WORDS:
        return False, "the review has no real reasoning"
    said = VERDICTS.get(line("Verdict").lower())
    if said is None:
        return False, "the review gives no clear verdict: '%s'" % line("Verdict")[:60]
    return said, "%s, against %s. Read %s" % (line("Verdict"), ", ".join(old), out)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("what", choices=["brief", "check"])
    p.add_argument("picture")
    p.add_argument("--room", required=True)
    a = p.parse_args(argv)
    if not os.path.isfile(a.picture):
        sys.exit("Can't read %s" % a.picture)
    place = place_of(os.path.splitext(os.path.basename(a.room))[0])
    if not place:
        sys.exit("No room file called %s" % a.room)
    old = earlier(a.picture, place)
    if not old:
        print("ok      the first picture of %s, so there is nothing to compare it with. Look at it hard: every later one is held to it" % place)
        return 0
    if a.what == "brief":
        print(brief(a.picture, place, old))
        return 0
    ok, text = check(a.picture, place, old)
    print("%-7s %s" % ({True: "ok", False: "MISS", "unsure": "UNSURE"}[ok], text))
    return int(ok is not True)


if __name__ == "__main__":
    sys.exit(main())
