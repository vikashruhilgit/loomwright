#!/usr/bin/env python3
"""Tests for voice_bank.py, on made-up sounds whose answers are known. No internet."""
import io
import os
import sys
import wave

import numpy as np

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "film"))
import voice_bank as v

RATE, bad, ran = 24000, 0, 0


def ok(name, cond, note=""):
    global bad, ran
    ran += 1
    bad += not cond
    print(("ok    " if cond else "FAIL  ") + name + (f"  [{note}]" if note else ""))


def voice(hz, per_s=4, secs=6, noise=0.0005, swing=0, weak_first=False, cut=None):
    """A buzz with voice-like overtones, in `per_s` bursts a second."""
    t = np.arange(int(secs * RATE)) / RATE
    f = hz * 2 ** (swing / 12 * np.sin(2 * np.pi * 0.5 * t))
    ph = 2 * np.pi * np.cumsum(f) / RATE
    x = sum(np.sin(k * ph) / k * (0.1 if weak_first and k == 1 else 1) for k in range(1, int((cut or 9000) / hz)))
    x = x * (0.03 + 0.97 * np.sin(np.pi * per_s * t) ** 2)
    x[: RATE // 2] = 0
    return x / np.abs(x).max() * 0.6 + np.random.default_rng(1).normal(0, noise, len(t))


for hz in (80, 110, 160, 220, 320):
    m = v.measure(voice(hz), RATE)
    ok(f"pitch {hz} Hz is read within 2%", abs(m["pitch_hz"] / hz - 1) < 0.02, m["pitch_hz"])
m = v.measure(voice(120, weak_first=True), RATE)
ok("a weak lowest note doesn't double the pitch", abs(m["pitch_hz"] - 120) < 3, m["pitch_hz"])
for n in (3, 5, 7):
    m = v.measure(voice(150, per_s=n), RATE)
    ok(f"{n} bursts a second are counted", abs(m["bumps_per_s"] - n) < 0.15 * n + 0.3, m["bumps_per_s"])
flat, lively = v.measure(voice(150), RATE), v.measure(voice(150, swing=5), RATE)
ok("a flat voice has no pitch range", flat["pitch_spread_st"] < 0.5, flat["pitch_spread_st"])
ok("a lively voice has a wide one", 8 < lively["pitch_spread_st"] < 10.5, lively["pitch_spread_st"])
ok("a clean clip has no problems", v.problems(flat) == [], str(v.problems(flat)))
ok("two ways of reading pitch agree", all(abs(v.pitch_again(voice(h), RATE) / h - 1) < 0.03 for h in (100, 150, 220)))
ok("pitch is unsure when they don't", "pitch unsure" in v.problems({**flat, "pitch_again_hz": flat["pitch_hz"] * 2}))
ok("noise is caught", "background noise" in v.problems(v.measure(voice(150, noise=0.03), RATE)))
ok("distortion is caught", "distorted" in v.problems(v.measure(np.clip(voice(150) * 4, -1, 1), RATE)))
ok("a muffled clip is caught", "muffled" in v.problems(v.measure(voice(150, cut=3000, noise=0.00001), RATE)))
for name, x in (("silence", np.zeros(RATE * 5)), ("plain noise", np.random.default_rng(2).normal(0, 0.1, RATE * 5))):
    try:
        v.measure(x, RATE)
        ok(f"{name} is refused, not measured", False)
    except ValueError:
        ok(f"{name} is refused, not measured", True)

b = io.BytesIO()
with wave.open(b, "wb") as w:
    w.setnchannels(2), w.setsampwidth(2), w.setframerate(RATE)
    w.writeframes((np.column_stack([voice(200)] * 2) * 32767).astype("<i2").tobytes())
x, rate = v.read_sound(b.getvalue())
ok("a sound file is read back", rate == RATE and abs(v.measure(x, rate)["pitch_hz"] - 200) < 4)

rows = [{"bank": "vctk", "gender": "FM"[i % 2], "accent": "Scottish  Edinburgh" if i < 4 else "Indian", "voice": f"{i:02}", "pitch_hz": 100 + i * 5, "bumps_per_s": 3 + (i % 5) / 2, "pitch_spread_st": 5, "problems": []} for i in range(30)]
rows[1]["problems"] = ["muffled"]
rows.append({"voice": "xx", "error": "broken"})
got, total = v.pick(rows, {"pitch": "low"}, 50)
ok("low means under 115 Hz, not the lowest third", {r["voice"] for r in got} == {"00", "02"}, total)
ok("noisy ones come back when asked", v.pick(rows, {"pitch": "low"}, 50, True)[1] == total + 1)
both = v.pick(rows, {"pitch": "high", "pace": "slow"}, 50)[0]
ok("two choices must both hold", both and all(r["pitch_hz"] >= 165 and r["bumps_per_s"] <= 3.5 for r in both))
ok("accent and gender narrow the choice", {r["voice"] for r in v.pick(rows, {}, 50, True, "vctk", "scottish", "F")[0]} == {"00", "02"})
ok("an unlabelled voice never claims an accent", v.pick([{**rows[0], "accent": "", "bank": "donated"}], {}, 5, accent="Scottish")[1] == 0)
lab = v.vctk_labels("ID  AGE  GENDER  ACCENTS  REGION COMMENTS \np225  23  F    English    Southern  England\np248  23  F    Indian  \n")
ok("vctk labels are read, with or without a region", lab == {"p225": {"age": 23, "gender": "F", "accent": "English Southern England"}, "p248": {"age": 23, "gender": "F", "accent": "Indian"}})
lab = v.zero_labels("| Name | File Name | Accent | Source |\n| --- | --- | --- | --- |\n| [A](u) | a_b.flac.flac | American, Texas | [T](u) |\n| [C](u) | c.flac | Dutch | [T](u) |\n")
ok("voice-zero labels are read, even a doubled ending", lab == {"a_b": {"accent": "American, Texas"}, "c": {"accent": "Dutch"}})
try:
    import soundfile
    f = io.BytesIO()
    soundfile.write(f, voice(200), RATE, format="FLAC")
    ok("a flac file is read back", abs(v.measure(*v.read_sound(f.getvalue()))["pitch_hz"] - 200) < 4)
except ImportError:
    print("skip  flac reading: tested on GitHub, where voice-zero is measured")
import pathlib
import tempfile
with tempfile.TemporaryDirectory() as d:
    out = pathlib.Path(d) / "p.html"
    v.page([{"voice": "a<b", "bank": "vctk", "listen": 'http://x/"y.wav', "accent": "Scottish", "age": 20}], out, "T")
    text = out.read_text()
ok("the listening page has a player and escapes odd names", text.count("<audio") == 1 and "a<b" not in text and '"y.wav' not in text)
keep = v.get
v.get = lambda url: b"not a sound"
ok("a broken clip is reported, not hidden", "error" in v.one({"voice": "a", "bank": "donated", "listen": "x"}))
v.get = lambda url: silent.getvalue()
silent = io.BytesIO()
with wave.open(silent, "wb") as w:
    w.setnchannels(1), w.setsampwidth(2), w.setframerate(RATE), w.writeframes(bytes(RATE * 6))
ok("a clip with no speech is skipped, not a failure", v.one({"voice": "a", "bank": "donated", "listen": "x"}).get("unclear") is True)
v.get = keep
print(f"\n{ran - bad} ok, {bad} failed")
sys.exit(bool(bad))
