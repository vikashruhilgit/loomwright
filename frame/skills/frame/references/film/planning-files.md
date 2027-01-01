# The planning files, with one worked example

A girl at a bus stop gives her umbrella to a cat. All sizes are in cm. `x` runs left to right, `y` is up, and `z` comes toward the camera from the back wall.

## Where everything goes

| What | Where | Saved online with the project? |
|---|---|---|
| Story, script, look, approvals, tries, what the checks said | `stories/NAME/` | Yes |
| One plan for each place | `previz/places/PLACE.json` | Yes |
| One camera in that place | `previz/rooms/VIEW.json` | Yes |
| One shot's people and objects | `previz/scenes/NAME_01.json` | Yes |
| Grey drawings | `previz/layouts/` | Yes |
| Reality sheets | `episodes/NAME/reality/` | Yes |
| Pictures and clips being checked | `assets/_review/` | No |
| Approved pictures and clips | `assets/`, with the story's name first | Yes |
| The finished film | `out/NAME/` | Large, so ask before adding it |

## 1. The place: `previz/places/bus_stop.json`
Everything built in. Each thing is a box from low to high. `shade` is its grey, 0 to 255.
```json
{"note": "The bus stop, from story.md",
 "fixed": {
  "wall": {"x": [-400, 600], "y": [0, 300], "z": [-10, 0], "shade": 150},
  "pavement": {"x": [-400, 600], "y": [-10, 0], "z": [0, 200], "shade": 100},
  "pole": {"x": [97, 103], "y": [0, 240], "z": [187, 193], "shade": 60}}}
```

## 2. The camera: `previz/rooms/bus_stop_wide.json`
- `turn` is the way it looks: 0 at the back wall, 90 to the right, 180 back toward us, 270 to the left.
- `f` is the lens in pixels: the picture's width x the lens in mm / 36. A 26 mm lens on a 1920 picture is about 1400.
- `horizon` is half the height for a level camera, and `cx` is half the width.
- `views` are crops of the same picture, all in its shape.
- `landmarks` stays empty until a painting of the place is approved. Then measure at least six points on it.
```json
{"note": "From the road, looking at the wall",
 "place": "bus_stop", "turn": 0, "origin": [0, 0],
 "plate": "previz/layouts/bus_stop_wide_blockout.png", "size": [1920, 1080],
 "camera": {"x": 100, "y": 120, "z": 540, "f": 1400, "cx": 960, "horizon": 540},
 "views": {"full": [0, 0, 1920, 1080], "girl": [400, 340, 1040, 700]},
 "floor": {"x": [-400, 600], "z": [0, 200]},
 "landmarks": []}
```
```bash
frame tool stage blockout previz/rooms/bus_stop_wide.json previz/layouts/bus_stop_wide_blockout.png
```

## 3. The shot: `previz/scenes/red_umbrella_01.json`
```json
{"room": "bus_stop_wide", "view": "full",
 "people": [{"name": "mio", "h": 130, "w": 32, "d": 18, "head": [16, 21], "at": [40, 185], "faces": 0, "show": "face", "pose": "stand",
             "hands": [{"at": [55, 90, 200], "on": "umbrella"}]}],
 "props": [{"name": "umbrella", "w": 8, "h": 70, "d": 8, "at": [55, 60, 200], "held": true},
           {"name": "cat", "w": 22, "h": 30, "d": 30, "at": [150, 0, 170], "on": "pavement"}]}
```

| Person | Meaning |
|---|---|
| `h`, `w`, `d` | Height, shoulder width, depth |
| `head` | Width and height of the head |
| `at` | Where they stand or sit: x, z |
| `faces` | Degrees: 0 looks at the camera, 90 to the right |
| `show` | What we must see: `face`, `three-quarter`, `profile`, `lost profile`, `back` |
| `pose`, `on` | `stand` or `sit`, and the seat's name |
| `hands` | `at` is x, y, z. `on` is what the hand holds or rests on. `elbow` is optional |

| Object | Meaning |
|---|---|
| `at` | x, height of its bottom, z |
| `on` or `held` | What it stands on, or `true` if a hand holds it |
| `round` | `pot` or `cup` |

Also: `contacts` for things that touch, `pours`, and `picture` for "a, left of, b".
```bash
frame tool stage check previz/scenes/red_umbrella_01.json
```
```bash
frame tool stage draw previz/scenes/red_umbrella_01.json previz/layouts/red_umbrella_01.png --plain
```
```bash
frame film plan red-umbrella 1 --route clip --scene previz/scenes/red_umbrella_01.json --layout previz/layouts/red_umbrella_01.png
```

**What it can't draw:** open umbrellas, cloth, anyone kneeling, lying or leaning far over, and animals with real shapes. Everything is a box. Use the nearest box for size and place, and describe the real thing in the reality sheet. If a correct staging still fails for that reason, tell the person, then run the plan command with `--scene none`.

## 4. The reality sheet: `episodes/red-umbrella/reality/red_umbrella_shot1.md`
One page that works out whether the shot could really happen, before anything is made. Each picture and each clip has its own, named after the file it makes. For a clip, its `Frame:` line is the approved picture it starts from.
```bash
frame tool reality new red-umbrella assets/red_umbrella_shot1.png
```
Fill in every `[[...]]`. Then print the brief and give it, word for word, to someone who hasn't seen the work, such as a new AI. An AI that can't start one stops here and asks the person.
```bash
frame tool reality brief episodes/red-umbrella/reality/red_umbrella_shot1.md
```
```bash
frame tool reality check episodes/red-umbrella/reality/red_umbrella_shot1.md
```
Changing the sheet, its pictures or the story's facts means a new review. If the reviewer says NOT POSSIBLE, change the staging or take it to the person. Don't ask again. Never write the review yourself.

## 5. The edit: `stories/red-umbrella/edit.json`
```json
{"format": "youtube", "fps": 24, "grain": 3,
 "pictures": [{"shot": "1", "file": "assets/red_umbrella_shot1.mp4", "in": 0.5, "out": 4, "scene": "rain", "sound": -12},
              {"shot": "2", "file": "assets/red_umbrella_shot2.png", "out": 3, "scene": "rain"}],
 "sound": [{"file": "stories/red-umbrella/sound/rain.wav", "role": "ambience", "at": 0, "gain": -8},
           {"file": "stories/red-umbrella/sound/line1.wav", "role": "dialogue", "at": 4.5}]}
```
