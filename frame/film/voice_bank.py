#!/usr/bin/env python3
"""Measure free voice banks online, and pick a few for a character.

  frame tool voice_bank measure OUT.json [--only NAME,NAME]   reads each clip into memory, saves only numbers
  frame tool voice_bank pick voices|LIST.json [--pitch low|mid|high] [--pace slow|mid|fast]
                                       [--tone even|mid|lively] [--bank NAME] [--accent WORD]
                                       [--gender F|M] [--names A,B] [-n 5] [--all] [--page OUT.html]

Banks: donated (Kyutai's volunteers, CC0), vctk (CC BY 4.0, credit needed), voice-zero (audiobook readers, CC0).
Only vctk states age and gender; vctk and voice-zero state accent, and voice-zero's is partly guesswork.
The numbers can't tell age, accent, warmth or whether someone is a man or a woman. A person picks by ear.
Pace is a count of loudness bumps, about one per syllable: good for ranking voices, not an exact speed.
"""
import argparse
import concurrent.futures
import html
import io
import json
import os
import re
import sys
import time
import urllib.request
import wave

import numpy as np

HF = "https://huggingface.co/kyutai/tts-voices/resolve/main/"
HF_LIST = "https://huggingface.co/api/models/kyutai/tts-voices/tree/main/{}?limit=1000"
ZERO = "https://raw.githubusercontent.com/OwenTyme/voice-zero/490cfbee850a6d409076f477c766f567000a79b6/voices/"
ZERO_LIST = "https://api.github.com/repos/OwenTyme/voice-zero/contents/voices?ref=490cfbee850a6d409076f477c766f567000a79b6"
VCTK_INFO = "https://raw.githubusercontent.com/seahore/PPG-GradVC/a2eda7d1428fd5aafff724e4cdd57a5e395c9a39/resources/filelists/vctk/speaker-info.txt"
BANKS = {"donated": "CC0", "vctk": "CC BY 4.0: credit the VCTK Corpus, University of Edinburgh", "voice-zero": "CC0"}
STEP = 0.01                     # seconds between readings
LOW, HIGH = 60, 420             # Hz, the pitch range of adult and child speech
BANDS = {"low": (0, 115), "mid": (115, 165), "high": (165, 999)}    # Hz; fixed, because most donated voices are low
GROUPS = {"pitch": ("pitch_hz", ("low", "mid", "high")),
          "pace": ("bumps_per_s", ("slow", "mid", "fast")),
          "tone": ("pitch_spread_st", ("even", "mid", "lively"))}


class Unclear(ValueError):
    """The clip was read, but there isn't enough speech in it to measure."""


def frames(x, size, hop):
    n = 1 + max(0, (len(x) - size) // hop)
    return x[np.arange(size)[None, :] + hop * np.arange(n)[:, None]]


def pitch(x, rate):
    """Pitch of each voiced moment, by how well the sound repeats itself."""
    size = int(0.05 * rate)
    f = frames(x, size, int(STEP * rate))
    f = f - f.mean(axis=1, keepdims=True)
    win = np.hanning(size)
    n = 2 ** int(np.ceil(np.log2(2 * size)))
    ac = np.fft.irfft(np.abs(np.fft.rfft(f * win, n)) ** 2, n)[:, :size]
    wac = np.fft.irfft(np.abs(np.fft.rfft(win, n)) ** 2, n)[:size]
    power = ac[:, :1] + 1e-12
    norm = ac / power / (wac / wac[0] + 1e-3)
    a, b = int(rate / HIGH), int(rate / LOW)
    loud = np.sqrt((f ** 2).mean(axis=1))
    out = []
    for row, level in zip(norm, loud):
        if level < 0.1 * np.percentile(loud, 95):
            continue
        part = row[a:b]
        best = part.max()
        if best < 0.6:
            continue
        peaks = np.flatnonzero((part[1:-1] >= part[:-2]) & (part[1:-1] > part[2:]) & (part[1:-1] > 0.9 * best)) + 1
        if not len(peaks):
            continue
        k = peaks[0] + a        # the first strong repeat, so not half the true pitch
        y0, y1, y2 = row[k - 1:k + 2]
        d = y0 - 2 * y1 + y2
        out.append(rate / (k + (0.5 * (y0 - y2) / d if d else 0)))
    return np.array(out)


def pitch_again(x, rate):
    """The same pitch by a different route: the note whose overtones add up strongest."""
    f = frames(x, int(0.085 * rate), int(0.02 * rate))
    level = np.sqrt((f ** 2).mean(axis=1))
    f = f[level > np.percentile(level, 70)] * np.hanning(f.shape[1])
    n = 16384
    spec = np.log(np.abs(np.fft.rfft(f, n)) + 1e-6)
    k = np.arange(int(LOW * n / rate), int(HIGH * n / rate))
    return float(np.median(k[sum(spec[:, k * i] for i in range(1, 6)).argmax(axis=1)]) * rate / n)


def loudness(x, rate):
    f = frames(x, int(0.03 * rate), int(STEP * rate))
    return 20 * np.log10(np.sqrt((f ** 2).mean(axis=1)) + 1e-6)


def bumps(db, floor):
    """Loudness peaks that stand 2 dB above the dips beside them."""
    s = np.convolve(np.pad(db, 3, mode="edge"), np.ones(7) / 7, "valid")
    count, low, high = 0, s[0], None
    for v in s:
        if high is None:
            low = min(low, v)
            if v > low + 2 and v > floor:
                high = v
        else:
            high = max(high, v)
            if v < high - 2:
                count, low, high = count + 1, v, None
    return count + (high is not None)


def measure(x, rate):
    x = np.asarray(x, dtype=float)
    p = pitch(x, rate)
    db = loudness(x, rate)
    top, quiet = np.percentile(db, 95), np.percentile(db, 5)
    talking = db > max(top - 25, quiet + 6)
    if len(p) < 50 or talking.sum() < 100:
        raise Unclear("under a second of clear speech")
    spec = (np.abs(np.fft.rfft(frames(x, 2048, 1024) * np.hanning(2048))) ** 2).mean(axis=0)
    hz = np.fft.rfftfreq(2048, 1 / rate)
    level = 10 * np.log10(spec + 1e-12)
    mid = np.median(p)
    return {"seconds": round(len(x) / rate, 1),
            "pitch_hz": round(float(mid), 1),
            "pitch_again_hz": round(pitch_again(x, rate), 1),
            "pitch_spread_st": round(float(12 * np.log2(np.percentile(p, 90) / np.percentile(p, 10))), 1),
            "bumps_per_s": round(float(bumps(db, top - 25) / (talking.sum() * STEP)), 2),
            "talking": round(float(talking.mean()), 2),
            "above_noise_db": round(float(top - quiet), 1),
            "clipped": round(float((np.abs(x) > 0.99).mean()), 5),
            "top_hz": int(hz[np.flatnonzero(level > level.max() - 60)[-1]])}


def problems(m):
    out = []
    if m["above_noise_db"] < 30:
        out.append("background noise")
    if m["clipped"] > 0.0005:
        out.append("distorted")
    if m["top_hz"] < 6000:
        out.append("muffled")
    if m["talking"] < 0.4:
        out.append("mostly silence")
    if not 0.77 < m["pitch_hz"] / m["pitch_again_hz"] < 1.3:
        out.append("pitch unsure")
    return out


def get(url, tries=4):
    for i in range(tries):
        try:
            head = {"User-Agent": "voice-list"}
            if url.startswith("https://api.github.com/") and os.environ.get("GITHUB_TOKEN"):
                head["Authorization"] = "Bearer " + os.environ["GITHUB_TOKEN"]
            with urllib.request.urlopen(urllib.request.Request(url, headers=head), timeout=30) as r:
                return r.read()
        except OSError:
            if i == tries - 1:
                raise
            time.sleep(2 ** i)


def read_sound(data):
    if data[:4] == b"fLaC":
        import soundfile
        x, rate = soundfile.read(io.BytesIO(data), always_2d=True)
        return x.mean(axis=1), rate
    with wave.open(io.BytesIO(data)) as w:
        if w.getsampwidth() != 2:
            raise ValueError("not 16-bit")
        x = np.frombuffer(w.readframes(w.getnframes()), "<i2").reshape(-1, w.getnchannels()).mean(axis=1) / 32768
        return x, w.getframerate()


def vctk_labels(text):
    """ID AGE GENDER ACCENT REGION rows; some have no region."""
    out = {}
    for line in text.splitlines()[1:]:
        w = line.split()
        if len(w) >= 4 and w[1].isdigit():
            out[w[0]] = {"age": int(w[1]), "gender": w[2], "accent": " ".join(w[3:])}
    return out


def zero_labels(text):
    """The accent column of Voice-Zero's table, by file name."""
    return {m[1].split(".")[0]: {"accent": m[2].strip()}
            for m in re.finditer(r"^\|[^|]*\|\s*([^|\s]+\.flac)\s*\|([^|]*)\|", text, re.M)}


def voices():
    """Every voice in every bank: where to hear it, and what its bank says about the person."""
    out = []
    for bank, folder in (("donated", "voice-donations"), ("vctk", "vctk")):
        info = vctk_labels(get(VCTK_INFO).decode()) if bank == "vctk" else {}
        for f in json.loads(get(HF_LIST.format(folder))):
            name = f["path"].rsplit("/", 1)[-1]
            if name.endswith(".wav") and "_enhanced" not in name:
                name = name[:-4].replace("_023", "") if bank == "vctk" else name[:-4]
                out.append({"voice": name, "bank": bank, "listen": HF + f["path"],
                            **info.get(name, info.get(name.lstrip("p"), {}))})
    info = zero_labels(get(ZERO + "README.md").decode())    # its table misspells some names, so the files decide
    for f in json.loads(get(ZERO_LIST)):
        if f["name"].endswith(".flac"):
            name = f["name"][:-5]
            out.append({"voice": name, "bank": "voice-zero", "listen": ZERO + f["name"], **info.get(name, {})})
    return out


def one(v):
    try:
        m = measure(*read_sound(get(v["listen"])))
        return {**v, **m, "problems": problems(m)}
    except Unclear as e:
        return {**v, "error": str(e), "unclear": True}
    except Exception as e:      # one bad clip must be reported, not stop the others
        return {**v, "error": f"{type(e).__name__}: {e}"}


def run(out, only=None):
    todo = [v for v in voices() if not only or v["voice"] in only]
    if not todo:
        sys.exit("MISS  no voices found")
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        rows = list(pool.map(one, todo))
    json.dump({"banks": BANKS, "voices": rows}, open(out, "w"), indent=1)
    bad = [r for r in rows if "error" in r]
    for bank in BANKS:
        mine = [r for r in rows if r["bank"] == bank]
        read = [r for r in mine if "error" not in r]
        print(f"{bank}: {len(read)} of {len(mine)} voices measured; {sum(not r['problems'] for r in read)} clean")
    for r in bad:
        print(f"{'skip' if r.get('unclear') else 'MISS'}  {r['voice']}: {r['error']}")
    return 1 if any(not r.get("unclear") for r in bad) or len(bad) > 0.05 * len(rows) else 0


def pick(rows, want, n=5, include_all=False, bank=None, accent=None, gender=None):
    """Voices that fit, nearest the middle of what was asked. Pitch uses fixed bands; pace and tone use thirds of the bank."""
    rows = [r for r in rows if "error" not in r]
    usable = [r for r in rows if (include_all or not r["problems"]) and (not bank or r["bank"] == bank)
              and (not accent or accent.lower() in r.get("accent", "").lower())
              and (not gender or r.get("gender") == gender)]
    score = {r["voice"]: 0.0 for r in usable}
    for what, word in want.items():
        key, words = GROUPS[what]
        order = np.sort([r[key] for r in rows])
        third = words.index(word)
        for r in usable:
            if r["voice"] not in score:
                continue
            if what == "pitch":
                lo, hi = BANDS[word]
                if lo <= r[key] < hi:
                    score[r["voice"]] += abs(r[key] - (lo + hi) / 2) / 1000
                else:
                    del score[r["voice"]]
                continue
            place = (np.searchsorted(order, r[key], "left") + np.searchsorted(order, r[key], "right")) / 2 / len(order)
            if not third / 3 <= place <= (third + 1) / 3:
                del score[r["voice"]]
            else:
                score[r["voice"]] += abs(place - (third + 0.5) / 3)
    good = sorted((r for r in usable if r["voice"] in score), key=lambda r: (score[r["voice"]], r["voice"]))
    return good[:n], len(good)


def page(rows, out, title):
    """A listening page: the clips play from their own banks, so nothing is saved here."""
    e = html.escape
    items = "".join(
        f"<li><h2>{e(r['voice'].replace('_', ' ').title() if r['bank'] == 'voice-zero' else r['voice'])}</h2>"
        f"<p>{e(', '.join(str(r[k]) for k in ('accent', 'age') if r.get(k)) or 'No details given')} &middot; {e(r['bank'])}</p>"
        f"<audio controls preload=none src=\"{e(r['listen'])}\"></audio></li>" for r in rows)
    open(out, "w").write(f"""<!doctype html><html lang=en><meta charset=utf-8><meta name=viewport content="width=device-width">
<title>{e(title)}</title><style>:root{{color-scheme:light dark}}body{{font:16px/1.5 system-ui;max-width:640px;margin:2rem auto;padding:0 1rem}}
h1{{font-size:1.5rem}}ol{{padding:0;list-style:none}}li{{padding:1rem 0;border-top:1px solid #8885}}h2{{font-size:1.1rem;margin:0}}p{{margin:.2rem 0 .6rem}}audio{{width:100%}}</style>
<h1>{e(title)}</h1><p>Press play to compare. Each person reads their own text, not our lines.</p><ol>{items}</ol></html>""")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    a = sub.add_parser("measure")
    a.add_argument("out")
    a.add_argument("--only", type=lambda s: s.split(","))
    b = sub.add_parser("pick")
    b.add_argument("list")
    for what, (_, words) in GROUPS.items():
        b.add_argument(f"--{what}", choices=words)
    b.add_argument("--bank", choices=list(BANKS))
    b.add_argument("--accent", help="only voices whose bank states this accent")
    b.add_argument("--gender", choices=("F", "M"), help="only vctk states this")
    b.add_argument("--names", type=lambda s: s.split(","), help="exactly these voices, in this order")
    b.add_argument("--page", help="also write a page to listen on")
    b.add_argument("--title", default="Voices to compare")
    b.add_argument("-n", type=int, default=5)
    b.add_argument("--all", action="store_true", help="include noisy or muffled clips")
    o = ap.parse_args()
    if o.cmd == "measure":
        return run(o.out, o.only)
    want = {w: getattr(o, w) for w in GROUPS if getattr(o, w)}
    rows = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "voices.json") if o.list == "voices" else o.list))["voices"]
    if o.names:
        by = {r["voice"]: r for r in rows if "error" not in r}
        lost = [n for n in o.names if n not in by]
        if lost:
            print("MISS  not in the list: " + ", ".join(lost))
            return 1
        got, total = [by[n] for n in o.names], len(o.names)
    else:
        got, total = pick(rows, want, o.n, o.all, o.bank, o.accent, o.gender)
    if not got:
        print("MISS  no voice fits all of that; drop one choice")
        return 1
    print(f"{total} fit; showing {len(got)}. Listen before choosing: numbers can't hear age, accent or warmth.")
    for r in got:
        said = ", ".join(str(r[k]) for k in ("gender", "age", "accent") if k in r)
        print(f"{r['voice']} ({r['bank']}{': ' + said if said else ''})  pitch {r['pitch_hz']:.0f} Hz, pace {r['bumps_per_s']:.1f}, tone range {r['pitch_spread_st']:.0f}"
              + (f"  ({', '.join(r['problems'])})" if r["problems"] else "") + f"\n      {r['listen']}")
    if o.page:
        page(got, o.page, o.title)
        print(f"page: {o.page}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
