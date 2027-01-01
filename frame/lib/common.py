"""Small shared helpers."""
import hashlib
import json
import os
import shutil
import subprocess
import sys

import cv2
import numpy as np

STILLS = (".png", ".jpg", ".jpeg", ".webp", ".bmp", ".tif", ".tiff")
CLIPS = (".mp4", ".mov", ".webm", ".m4v", ".gif")


class Stop(Exception):
    """Something the person has to fix. Shown without a traceback."""


def need(ok, text):
    if not ok:
        raise Stop(text)


def sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for part in iter(lambda: f.read(1 << 20), b""):
            h.update(part)
    return h.hexdigest()


def load(path, what):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except FileNotFoundError:
        raise Stop("there is no %s at %s" % (what, path))
    except ValueError as e:
        raise Stop("%s isn't valid JSON: %s" % (path, e))


def save(path, data):
    part = path + ".part"
    with open(part, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=1, ensure_ascii=False)
    os.replace(part, path)


def picture(path):
    need(os.path.isfile(path), "there is no file at %s" % path)
    img = cv2.imdecode(np.fromfile(path, np.uint8), cv2.IMREAD_COLOR)
    need(img is not None, "%s can't be opened as a picture" % path)
    return img


def write_png(path, img):
    ok, data = cv2.imencode(".png", img)
    need(ok, "can't make a PNG")
    data.tofile(path)


def is_clip(path):
    return path.lower().endswith(CLIPS)


def run(cmd):
    need(shutil.which(cmd[0]), "%s isn't installed" % cmd[0])
    r = subprocess.run(cmd, capture_output=True, text=True)
    need(r.returncode == 0, "%s failed: %s" % (cmd[0], r.stderr.strip()[-400:]))
    return r.stdout + r.stderr


def clip_facts(path):
    need(os.path.isfile(path), "there is no file at %s" % path)
    d = json.loads(subprocess.run(["ffprobe", "-v", "error", "-show_streams", "-show_format", "-of", "json", path],
                                  capture_output=True, text=True).stdout or "{}")
    v = next((s for s in d.get("streams", []) if s["codec_type"] == "video"), None)
    need(v, "there is no moving picture in %s" % path)
    a, b = (v.get("avg_frame_rate") or "0/1").split("/")
    return {"w": v["width"], "h": v["height"], "fps": float(a) / float(b) if float(b) and float(a) else 24.0,
            "seconds": float(d["format"].get("duration") or v.get("duration") or 0),
            "sound": any(s["codec_type"] == "audio" for s in d["streams"])}


def frames(path, width=None):
    """Every frame, made smaller if asked. Small ones only, or a long clip fills the memory."""
    cap, out = cv2.VideoCapture(path), []
    while True:
        ok, f = cap.read()
        if not ok:
            break
        if width and f.shape[1] > width:
            f = cv2.resize(f, (width, round(f.shape[0] * width / f.shape[1])), interpolation=cv2.INTER_AREA)
        out.append(f)
    cap.release()
    need(len(out) > 2, "%s has too few frames" % path)
    return out


def say(kind, text):
    print("%-5s %s" % (kind, text))


def warn(text):
    print(text, file=sys.stderr)
